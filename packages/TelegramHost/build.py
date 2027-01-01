#!/usr/bin/env python3
import argparse
import errno
import hashlib
import json
import os
import platform
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, contextmanager, nullcontext
from functools import cache
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(PACKAGE))
import mac

ROOT = PACKAGE.parents[1]
WINDOW = ROOT / "packages/Loom/Devkit/gpui"
WINDOW_WITH_APP = ROOT / "rust/window/Cargo.toml"
LIBRARY = WINDOW / "target/release"
CALLS = ROOT / "core-xprojects/calls/calls.py"
CALL_ENGINE = ROOT / "core-xprojects/calls/build"
FFMPEG = ROOT / "core-xprojects/ffmpeg/build"
RUST = [ROOT / "submodules/telegram-ios/third-party" / name for name in ("mtproto-engine/rust-toolchain.toml", "tinyasr/patches")]
sys.path[:0] = [str(ROOT / "tools/package-app"), str(ROOT / "core-xprojects"), str(ROOT / "tools/engine")]
import stamp
from linked import LinkedSources
from package import ARCHITECTURES, PROGRAM, SYSTEM, app_information, copy_data, copy_swift_libraries, load, swift_target, windows_resource
import requirements
from swift_environment import swift_environment
import unchanged
VISUAL_STUDIO = ["-Xcxx", "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH"] if SYSTEM == "Windows" else []
HELPER_ENVIRONMENT = {"TELEGRAM_RUST_STANDALONE": "1"}
HELPER_FLAGS = ["--configuration", "release", "--manifest-cache", "none", *(["--disable-build-manifest-caching"] if SYSTEM == "Linux" else []), *VISUAL_STUDIO]
EXPORT_TEMPLATES = "packages/ChatExportUI/Sources/ChatExport/Templates"
BRIDGE = ("../rust/app/build.sh", "loom_bridge", f"rust packages/Loom/rust {EXPORT_TEMPLATES}")
MEDIA_LIBRARIES = (
    ("loom-media/build.sh", "loom_media", "packages/Loom/Devkit/media", ""),
    ("tlottie/build.sh", "tlottie", "submodules/tlottie", ""),
    ("tinyasr/build.sh", "tinyasr", "submodules/tinyasr", SYSTEM.lower()),
)
HELPER_LIBRARIES = (*MEDIA_LIBRARIES, (*BRIDGE, ""))
HELPERS = {"CallsMediaIsolation": ["CallAudioService", "CallPartsService", "CallVideoService"], "DocumentXPC": ["DocumentService", "DocumentFastService", "DocumentRecognitionService"], "ImageDecodeXPC": ["ImageDecodeService"], "LiveCaptions": ["LiveCaptionsService"], "LoomApps": ["loom-app-host"], "LoomCompilerXPC": ["LoomAssetService", "LoomCompileService"], "MediaDecodeXPC": ["MediaDecodeService", "MediaDecodeStandbyService"], "TelegramXPC": ["AudioDecodeService", "LottieRenderService", "CodeHighlightService", "ModelPreviewService"]}
OFFICIAL_SKINS = ROOT / "skins/OfficialSkins"
OFFICIAL_PAGES = "OfficialPages"
UNRECORDED = set()
GRAMMARS = ROOT / "submodules/libprisma/libprisma/grammars.dat"
SYSTEM_HEADERS = Path("/usr/include")
XPC_SERVICES = Path("Contents/XPCServices")


def run(*command, cwd=PACKAGE, output=None, **environment):
    env = os.environ | environment
    if SYSTEM == "Windows" and command[0] == "swift" and not env.get("PYTHON") and sys.executable:
        env["PYTHON"] = sys.executable
    with swift_environment(command[0], env, linux=SYSTEM == "Linux") as effective_environment:
        return subprocess.run([str(part) for part in command], cwd=cwd, env=effective_environment, check=True, stdout=output, encoding="utf-8").stdout


def architecture():
    machine = platform.machine().lower()
    return ARCHITECTURES.get(machine) or sys.exit(f"Unsupported call engine architecture: {machine}")


def call_library():
    return CALL_ENGINE / architecture() / "lib" / ("call_engine.dll" if SYSTEM == "Windows" else "libcall_engine.so")


def calls_ready():
    library = call_library()
    return library.is_file() and load(CALLS).libraries_present(library.parents[1])


def default_jobs():
    process_count = getattr(os, "process_cpu_count", None)
    affinity = getattr(os, "sched_getaffinity", None)
    try:
        if process_count is not None:
            available = process_count()
        elif affinity is not None:
            available = len(affinity(0))
        else:
            available = None
    except OSError:
        available = None
    return available or os.cpu_count() or 1


def call_engine(jobs=None):
    library = call_library()
    if jobs or not (library.parents[1] / "SHA256SUMS").is_file():
        run(sys.executable, "-B", CALLS.with_name("calls_windows.py") if SYSTEM == "Windows" else CALLS, CALL_ENGINE, "--jobs", jobs or default_jobs(), "--arch", architecture())
    if not library.is_file():
        sys.exit(f"Call engine library not found: {library}")
    return library.parent


def build_app(*command, **folders):
    try:
        run(*command, **folders)
    except subprocess.CalledProcessError:
        calls = CALL_ENGINE / architecture()
        if SYSTEM != "Darwin" and calls.is_dir() and not stamp.saved(calls) and not (calls / stamp.UNFINISHED).is_file():
            sys.exit(f"The app didn't build, and nothing says what {calls} was built from, so it may be older than its sources. Remove it and run build.py again")
        raise


def bash(script, *arguments):
    program = "bash"
    if SYSTEM == "Windows":
        folders = Path(shutil.which("git") or "").resolve().parents
        program = next((folder / "bin/bash.exe" for folder in folders if (folder / "bin/bash.exe").is_file()), None) or sys.exit("Install Git for Windows and put its cmd folder on PATH: its bash runs the scripts of the libraries")
    run(program, ROOT / "core-xprojects" / script, *arguments)


def rust_sources(path):
    if path == ROOT / EXPORT_TEMPLATES:
        return {file.name: hashlib.sha256(file.read_bytes()).hexdigest() for file in path.iterdir() if file.suffix in (".html", ".css", ".js")}
    files = stamp.contents(path)
    if path == ROOT / "packages/Loom/rust":
        for name in ("compiler/FEATURES.md", "tools/resources/library-intro.md", "../Sources/LoomUI/Shaders/LoomShaderHeader.metal"):
            files[name] = hashlib.sha256((path / name).read_bytes()).hexdigest()
    return files


def bridge_output(record):
    if len(record) == 2 and re.fullmatch(r"bridge-v1:[0-9a-f]{64}", record[1]):
        return record[1]
    return None


def rust_library(script, name, sources, *arguments, inside="", build=True, cargo_tree=None):
    folder = arguments[-1] if arguments else (ROOT / "core-xprojects" / script).parent.resolve() / "build" / inside
    library = folder / (f"{name}.lib" if SYSTEM == "Windows" else f"lib{name}.a")
    outputs = [library]
    if SYSTEM == "Windows" and any(script == media[0] for media in MEDIA_LIBRARIES):
        outputs.append(library.with_suffix(".dll"))
    ready = all(file.is_file() for file in outputs)
    cargo_ready = cargo_tree is None or all((cargo_tree / path).is_file() for path in (
        "Cargo.toml", "Cargo.lock", "src/lib.rs", "patched/tinyasr/Cargo.toml", "patched/tinyasr/src/lib.rs",
        "upstream/tinylid/Cargo.toml", "upstream/tinylid/src/lib.rs",
    ))
    if not build and (not ready or not cargo_ready):
        return False
    cache_stamp = () if cargo_tree is None else (str(cargo_tree),)
    flags = next(((key, os.environ[key]) for key in ("CARGO_ENCODED_RUSTFLAGS", "RUSTFLAGS") if key in os.environ), None)
    scripts = [ROOT / "core-xprojects" / script, ROOT / "core-xprojects/keep-c-functions.sh"]
    if SYSTEM == "Windows" and any(script == entry[0] for entry in HELPER_LIBRARIES):
        scripts.append(ROOT / "core-xprojects/windows-msvc-path.sh")
    built = stamp.digest([*scripts, *RUST, *(ROOT / source for source in sources.split())], SYSTEM, platform.machine(), flags, *cache_stamp, read=rust_sources)
    bridge = script == BRIDGE[0] and SYSTEM in ("Linux", "Windows")
    saved = stamp.saved(folder) if ready and cargo_ready and built else []
    current = saved and saved[0] == built and bridge_output(saved) if bridge else saved == [built]
    if current:
        stamped = (folder / stamp.NAME).stat().st_mtime_ns
        if all(file.stat().st_mtime_ns <= stamped for file in outputs):
            return True
    if not build:
        return False
    stamp.begin(folder)
    bash(script, *arguments)
    if bridge:
        # The bridge build keeps the archive when its bytes are unchanged. Only the input stamp needs to advance then.
        inputs = native_link_inputs(folder, library=name)
        if not inputs:
            sys.exit(f"Cannot read the Rust bridge just built in {folder}")
        stamp.finish(folder, built, "bridge-v1:" + stamp.digest([], inputs))
    else:
        stamp.finish(folder, built)
    return True


def speech_library(*, build=True):
    source = ROOT / "third-party/speech-native"
    output = ROOT / "core-xprojects/speech-native/build"
    cargo_tree = None
    if SYSTEM == "Linux":
        cache = os.environ.get("TELEGRAM_CARGO_CACHE_PATH") or output / "cargo"
        cargo_tree = (PACKAGE / cache / "speech-native").resolve()
    return rust_library("speech-native/speech-native/build.sh", "telegram_speech", "third-party/speech-native", source, output, build=build, cargo_tree=cargo_tree)


def cargo_library(command: list[str | Path | int], folder: Path, manifest: Path, filename: str, *flags: str) -> Path:
    messages = run(*command, "--message-format=json-render-diagnostics", *flags, cwd=folder, output=subprocess.PIPE)
    libraries = set()
    for line in messages.splitlines():
        if not line.startswith("{"):
            continue
        message = json.loads(line)
        if message.get("reason") == "compiler-artifact" and message.get("manifest_path") == str(manifest):
            libraries.update(Path(file) for file in message["filenames"] if Path(file).name == filename)
    if len(libraries) != 1:
        sys.exit(f"Cargo did not report exactly one {filename} for {manifest}")
    library = libraries.pop()
    if not library.is_file():
        sys.exit(f"Cargo reported {filename} at {library}, but the file is missing")
    return library.parent


def engine_library(engine: Path, jobs: int) -> Path:
    native = engine / "native"
    command = ["cargo", "build", "--release", "--jobs", jobs, "--target-dir", native / "target"]
    filename = "client_native.lib" if SYSTEM == "Windows" else "libclient_native.a"
    return cargo_library(command, native, native / "Cargo.toml", filename)


def window_library(jobs: int) -> Path:
    """The window of Loom with the Rust crates of the app in the same library: a program must have only one library in Rust. The lock file is Loom's own, cargo adds the crates of this repository."""
    shutil.copyfile(WINDOW / "Cargo.lock", WINDOW_WITH_APP.with_name("Cargo.lock"))
    requested = os.environ.get("CARGO_BUILD_TARGET")
    filter_platform = SYSTEM == "Linux" or (SYSTEM == "Darwin" and not requested)
    target = ["--filter-platform", requested or "host-tuple"] if filter_platform else []
    run("cargo", "metadata", "--format-version", "1", "--manifest-path", WINDOW_WITH_APP, *target, cwd=WINDOW, output=subprocess.DEVNULL)
    command = ["cargo", "rustc", "--locked", "--release", "--lib", "--jobs", jobs, "--manifest-path", WINDOW_WITH_APP, "--target-dir", LIBRARY.parent]
    filename = {"Linux": "libloom_gpui.so", "Windows": "loom_gpui.dll", "Darwin": "libloom_gpui.dylib"}[SYSTEM]
    return cargo_library(command, WINDOW, WINDOW_WITH_APP, filename, *(mac.WINDOW_FLAGS if SYSTEM == "Darwin" else []))


def forget_older(program):
    libraries = [file for pattern in ("*/build", "*/build/*") for file in (ROOT / "core-xprojects").glob(f"{pattern}/{stamp.NAME}")]
    libraries.extend((ROOT / "rust/app/build").glob(stamp.NAME))
    if program.is_file() and (not executable(program) or any(library.stat().st_mtime > program.stat().st_mtime for library in libraries)):
        program.unlink()


def executable(program):
    try:
        info = os.stat(program)
        return stat.S_ISREG(info.st_mode) and info.st_size > 0 and (SYSTEM != "Linux" or os.access(program, os.X_OK))
    except OSError:
        return False


def check_executable(program):
    if not executable(program):
        sys.exit(f"Cannot execute the helper just built: {program}")


def build_ffmpeg(jobs):
    if SYSTEM == "Windows":
        run(sys.executable, "-B", FFMPEG.parent / "ffmpeg_windows.py", FFMPEG / architecture(), "--jobs", jobs)
    else:
        run(sys.executable, "-B", CALLS, FFMPEG, "--ffmpeg", "--jobs", jobs)


def ffmpeg_ready():
    if SYSTEM == "Windows":
        folder = FFMPEG / architecture()
        return load(CALLS.parent.parent / "ffmpeg/ffmpeg_windows.py").outputs_present(folder) and not (folder / stamp.UNFINISHED).is_file()
    if SYSTEM == "Linux":
        folder = FFMPEG / architecture()
        if (folder / stamp.UNFINISHED).is_file() or not (folder / "include/libavformat/avformat.h").is_file():
            return False
        calls = load(CALLS)
        return calls.ffmpeg_headers_present(folder) and calls.libraries_present(folder)
    return True


def copy_swift_runtime(output):
    architecture, folders = swift_target()
    copy_swift_libraries(output, architecture, [*folders, *os.get_exec_path()], copy=place_helper_file)


def native_stamps(manifests, asked=()):
    found = {}
    names = {name for manifest in manifests for name in re.findall(r"([\w.-]+)/build\b", manifest.read_text(encoding="utf-8"))}
    if "CLIENT_CALLS_LIBRARY" in asked:
        names.add("calls")
    for name in sorted(names):
        folder = ROOT / ("rust" if name == "app" else "core-xprojects") / name / "build"
        active = folder / architecture()
        if active.is_dir():
            stamps = sorted(active.glob(stamp.NAME))
            unfinished = (active / stamp.UNFINISHED).is_file()
        else:
            stamps = sorted([*folder.glob(stamp.NAME), *folder.glob(f"*/{stamp.NAME}")])
            unfinished = any(folder.glob(stamp.UNFINISHED)) or any(folder.glob(f"*/{stamp.UNFINISHED}"))
        if folder.is_dir() and not stamps and not unfinished:
            UNRECORDED.add(folder)
        if folder.is_dir() and (not stamps or unfinished):
            raise LookupError(f"nothing says what {folder} was built from")
        records = [file.read_text().split() for file in stamps]
        if name == "app" and len(records) == 1 and (output := bridge_output(records[0])):
            records = [[output]]
        found[name] = records
    return found


@cache
def tracked(path, resource=False, required=frozenset()):
    found = stamp.contents(path, () if resource else stamp.LEFT_OUT, required=required, resource=resource)
    if not found or not required <= found.keys():
        raise OSError(f"git could not read all inputs in {path}")
    return found


def helper_manifest(path, version):
    match = re.search(r"\bSwift version (\d+)\.(\d+)(?:\.(\d+))?", version)
    if not match:
        if any(path.parent.glob("Package@swift-*.swift")):
            raise LookupError(f"unknown Swift version for {path}")
        return path
    major, minor, patch = match.groups("0")
    for suffix in (f"{major}.{minor}.{patch}", f"{major}.{minor}", major):
        candidate = path.with_name(f"Package@swift-{suffix}.swift")
        if candidate.is_file():
            return candidate
    return path


def helper_flags(name):
    if SYSTEM == "Windows" and name == "loom-app-host" and "--disable-build-manifest-caching" not in HELPER_FLAGS:
        return [*HELPER_FLAGS, "--disable-build-manifest-caching"]
    return HELPER_FLAGS


def fingerprint(sources, version, name, linked, ready=None, observations=None, pool=None, bridges=None):
    try:
        manifests, folders, resources, swift_folders = sources.result()
        manifests = [helper_manifest(path, version) for path in manifests]
        manifest_text = {manifest.parent: manifest.read_text(encoding="utf-8") for manifest in manifests}
        asked = {key for text in manifest_text.values() for key in re.findall(r'environment\["(\w+)"\]', text)}
        paths = [*manifests, *sorted(folders), *sorted(resources.difference(manifests, folders))]

        def read_raw(path):
            if path in manifests and path.is_symlink():
                return tracked(path, required=frozenset([path.name]))
            required = folders.get(path, frozenset())
            return tracked(path, path in resources, required)

        def read_static(path):
            files = read_raw(path)
            if path in swift_folders and path not in resources and all(re.search(r"\bexclude\s*:", manifest_text.get(folder, "")) for folder, _ in swift_folders[path]):
                required = folders.get(path, frozenset())
                return {name: value for name, value in files.items() if not name.lower().endswith(".swift") or name in required}
            return files

        verified_exclusions = set()
        def read_filtered(path):
            required = folders.get(path, frozenset())
            files = read_raw(path)
            if path in swift_folders and path not in resources:
                unlisted = {name for name in files if name.lower().endswith(".swift") and name not in required}
                if all(re.search(r"\bexclude\s*:", manifest_text.get(folder, "")) for folder, _ in swift_folders[path]):
                    evaluated = {}
                    for folder, target_name in swift_folders[path]:
                        manifest = linked.evaluated_manifest(folder, environment)
                        if not manifest or any(t.get("pluginUsages") or t.get("type") in ("plugin", "macro") for t in manifest.get("targets", [])):
                            return files
                        target = next((t for t in manifest.get("targets", []) if t["name"] == target_name), None)
                        if not target:
                            return files
                        default = "Tests" if target.get("type") == "test" else "Sources"
                        if (folder / (target.get("path") or f"{default}/{target_name}")).resolve() != path.resolve():
                            return files
                        excluded = [Path(exclusion) for exclusion in target.get("exclude", [])]
                        if not excluded:
                            return files
                        unlisted = {name for name in unlisted if any(not entry.is_absolute() and ".." not in entry.parts and Path(name).is_relative_to(entry) for entry in excluded)}
                        evaluated[folder] = manifest
                    for folder in sorted(manifest_text):
                        if folder not in evaluated:
                            other = linked.evaluated_manifest(folder, environment)
                            if not other or any(t.get("pluginUsages") or t.get("type") in ("plugin", "macro") for t in other.get("targets", [])):
                                return files
                            evaluated[folder] = other
                    verified_exclusions.add(path)
                    return {"files": {name: value for name, value in files.items() if name not in unlisted}, "manifests": [evaluated[folder] for folder in sorted(evaluated)]}
            return files

        environment = os.environ | HELPER_ENVIRONMENT
        options = (version, SYSTEM, platform.machine(), helper_flags(name), {key: environment.get(key) for key in sorted(asked)}, native_stamps(manifests, asked))
        if "LOOM_RUST_LIBRARY" in asked and "LOOM_RUST_LIBRARY" in environment:
            bridge = bridge_inputs() if bridges is None else bridges(name)
            if bridge is False:
                raise LookupError("unverified external loom_bridge")
            options += (bridge,)
        if SYSTEM == "Windows" and name == "loom-app-host" and "LOOM_HOST_LIBRARY" in environment:
            options += (window_link_input(environment["LOOM_HOST_LIBRARY"]),)
        raw = stamp.digest(paths, *options, read=read_raw)
        if not raw or ready is None:
            return raw
        folder = ready / name
        previous = stamp.saved(folder)
        cached = helper_fingerprint_record(folder, previous)
        if cached and raw in (previous[0], cached["raw"]):
            if observations is not None:
                observations[name] = cached
            return previous[0]
        if observations is None and previous == [raw]:
            return raw
        if not swift_folders or not any(re.search(r"\bexclude\s*:", text) for text in manifest_text.values()):
            return raw
        static = stamp.digest(paths, *options, read=read_static)
        def record(built, snapshots=None):
            try:
                filtered = stamp.digest(paths, *options, read=read_filtered)
            except (KeyError, LookupError, OSError, ValueError, subprocess.CalledProcessError):
                filtered = None
            checked = {path: snapshots[path] for path in verified_exclusions} if snapshots is not None else {}
            return {"built": built, "raw": raw, "static": static, "filtered": filtered if filtered and filtered != raw else None}, checked
        if not cached or not static or static != cached["static"]:
            if observations is not None:
                if pool:
                    snapshots = {path: (folders.get(path, frozenset()), excluded_snapshot(path, folders.get(path, frozenset())))
                                 for path in swift_folders if path not in resources and all(re.search(r"\bexclude\s*:", manifest_text.get(folder, "")) for folder, _ in swift_folders[path])}
                    observations[name] = pool.submit(record, raw, snapshots)
                else:
                    observations[name] = record(raw)[0]
            return raw
        candidate, _ = record(raw)
        if candidate["filtered"] and candidate["filtered"] == cached["filtered"]:
            candidate["built"] = previous[0]
        if observations is not None:
            observations[name] = candidate
        return candidate["built"]
    except (KeyError, LookupError, OSError, ValueError, subprocess.CalledProcessError) as reason:
        print(f"{name} is built in any case: {reason}", flush=True)
        return ""


def excluded_snapshot(path, required):
    def failed(error):
        raise error
    try:
        found = {}
        for folder, dirs, names in os.walk(path, onerror=failed):
            dirs[:] = [name for name in dirs if name not in (".git", ".build", "__pycache__")]
            if any(name.lower().endswith(".swift") and (Path(folder) / name).is_symlink() for name in dirs):
                return None
            for name in names:
                file = Path(folder) / name
                relative = file.relative_to(path).as_posix()
                if name.lower().endswith(".swift") and relative not in required:
                    before = file.lstat()
                    if not stat.S_ISREG(before.st_mode) or before.st_size > 16 * 1024 * 1024:
                        return None
                    flags = os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
                    digest = hashlib.sha256()
                    with os.fdopen(os.open(file, flags), "rb") as stream:
                        opened = os.fstat(stream.fileno())
                        if not stat.S_ISREG(opened.st_mode) or (before.st_dev, before.st_ino) != (opened.st_dev, opened.st_ino):
                            return None
                        size = 0
                        for block in iter(lambda: stream.read(1024 * 1024), b""):
                            size += len(block)
                            if size > 16 * 1024 * 1024:
                                return None
                            digest.update(block)
                    found[relative] = digest.hexdigest()
        return found
    except OSError:
        return None


def exclusions_unchanged(snapshots):
    return all(before is not None and excluded_snapshot(path, required) == before
               for path, (required, before) in snapshots.items())


def helper_fingerprint_record(folder, previous):
    if len(previous) != 1:
        return None
    try:
        record = json.loads((folder / "swift-exclusions.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if isinstance(record, dict) and record.get("built") == previous[0] and isinstance(record.get("raw"), str) and re.fullmatch(r"[0-9a-f]{64}", record["raw"]) and isinstance(record.get("static"), str) and re.fullmatch(r"[0-9a-f]{64}", record["static"]) and (record.get("filtered") is None or isinstance(record.get("filtered"), str) and re.fullmatch(r"[0-9a-f]{64}", record["filtered"])):
        return record
    return None


def store_helper_fingerprint(folder, record):
    if stamp.saved(folder) != [record["built"]]:
        return
    path = folder / "swift-exclusions.json"
    if helper_fingerprint_record(folder, [record["built"]]) == record:
        return
    temporary = path.with_suffix(".tmp")
    try:
        temporary.write_text(json.dumps(record), encoding="utf-8")
        os.replace(temporary, path)
    except OSError:
        pass


def fingerprints(sources=None, ready=None, observations=None, deferred=None, bridges=None):
    bridge = bridge_inputs()

    def for_helper(name):
        if bridges is not None:
            bridges[name] = bridge
        return bridge

    UNRECORDED.clear()
    os.environ["CLIENT_CALLS_LIBRARY"] = (CALL_ENGINE / architecture() / "lib").as_posix()
    sources, version = sources or LinkedSources(), run("swift", "--version", output=subprocess.PIPE)
    with ThreadPoolExecutor(max_workers=len(HELPERS)) as pool:
        pending = {(package, name): pool.submit(sources.of, ROOT / "packages" / package, name, fingerprint_sources=True) for package, names in HELPERS.items() for name in names}
        return {key: fingerprint(result, version, key[1], sources, ready, observations, deferred, for_helper) for key, result in pending.items()}


def is_ready(folder, name, known):
    program = folder / PROGRAM(name)
    return bool(known) and stamp.saved(folder) == [known] and executable(program)


def helpers_can_run(ready, output):
    if SYSTEM == "Darwin":
        return True
    if SYSTEM == "Windows" and "LoomApps" in HELPERS and not current_window_library(ready):
        return False
    return all(executable(folder / PROGRAM(name)) for names in HELPERS.values() for name in names
               for folder in (ready / name, output))


def build_helper(package, name, ready, jobs, bridge=None, paths=None):
    folder, shared = ROOT / "packages" / package, ready.parent.with_name("helpers-build")
    paths = {} if paths is None else paths
    if folder not in paths:
        paths[folder] = products("release", "--scratch-path", shared, cwd=folder, **HELPER_ENVIRONMENT)
    built = paths[folder]
    program = built / PROGRAM(name)
    record = built / f".{name}-bridge.json"
    if override_changed(record, bridge):
        program.unlink(missing_ok=True)
        built.mkdir(parents=True, exist_ok=True)
        record_override(record, False)
    else:
        forget_older(program)
    with short_folder(shared) as short:
        run("swift", "build", "--product", name, *short, *helper_flags(name), "--jobs", jobs, cwd=folder, **HELPER_ENVIRONMENT)
    check_executable(program)
    if bridge is not None or record.exists():
        record_override(record, bridge)
    if ready.exists():
        shutil.rmtree(ready)
    stamp.begin(ready)
    check_executable(shutil.copy2(program, ready))
    return built


def skin_compiler(scratch, jobs):
    folder, shared = ROOT / "packages/LoomTelegramCLI", scratch / "helpers-build"
    with short_folder(shared) as short:
        run("swift", "build", "--product", "loomc-telegram", *short, *HELPER_FLAGS, "--jobs", jobs, cwd=folder, **HELPER_ENVIRONMENT)
    return products("release", "--scratch-path", shared, cwd=folder, **HELPER_ENVIRONMENT) / PROGRAM("loomc-telegram")


def pack_skins(options, scratch, output):
    ready = SYSTEM != "Darwin" and options.configuration == "release" and not options.only_app and not options.test
    tool = skin_compiler(scratch, options.jobs) if ready else None
    compiled = ["--compiled", scratch / "skins", "--tool", tool] if ready else []
    run(sys.executable, "-I", OFFICIAL_SKINS.with_name("pack.py"), "--official", *compiled, cwd=ROOT)
    shutil.rmtree(output / OFFICIAL_PAGES, ignore_errors=True)
    for skin in sorted(OFFICIAL_SKINS.glob("*.compiled")) if ready else []:
        run(tool, "skin-pages", skin, output, output / OFFICIAL_PAGES)


def resource_bundles(folder):
    return [file for pattern in ("*.bundle", "*.resources") for file in folder.glob(pattern) if file.is_dir()]


def bundle_stamp(folder):
    def member(file):
        if file.is_dir():
            return str(file.relative_to(folder)), "dir"
        digest = hashlib.sha256()
        with file.open("rb") as stream:
            for block in iter(lambda: stream.read(131072), b""):
                digest.update(block)
        return str(file.relative_to(folder)), digest.hexdigest()

    members = sorted(member(file) for bundle in resource_bundles(folder) for file in (bundle, *bundle.rglob("*")))
    programs = sorted((package, name) for package, names in HELPERS.items() for name in names)
    if SYSTEM == "Windows":
        programs = ("declared", [(package, name, stamp.saved(folder.parent / name)) for package, name in programs])
    return stamp.digest([], programs, members)


def bundles_ready(ready):
    folder = ready / "bundles"
    return stamp.saved(folder) == [bundle_stamp(folder)]


def check_helpers(ready):
    window = saved_window_library(ready)
    with helper_window_library(window):
        known = fingerprints(ready=ready)
    libraries = [name for script, name, sources, inside in HELPER_LIBRARIES if not rust_library(script, name, sources, inside=inside, build=False)]
    bundles = bundles_ready(ready)
    missing = libraries + [name for (_, name), one in known.items() if not bundles or not is_ready(ready / name, name, one)]
    if missing:
        first = f"Remove {', '.join(map(str, sorted(UNRECORDED)))}, which nothing says what it was built from, and run" if UNRECORDED else "Run"
        sys.exit(f"--only-app needs the helpers of the same sources, and these are missing or older: {', '.join(missing)}. {first} build.py once without it")
    return window


@contextmanager
def helper_cache_lock(ready):
    lock = ready.with_name(ready.name + ".lock")
    lock.parent.mkdir(parents=True, exist_ok=True)
    with lock.open("a+b") as handle:
        if os.name == "nt":
            import msvcrt
            waiting = False
            while True:
                handle.seek(0)
                try:
                    msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
                    break
                except OSError as error:
                    if error.errno not in (errno.EACCES, errno.EAGAIN, errno.EDEADLK):
                        raise
                    if not waiting:
                        print(f"Waiting for the helper cache in {ready}", flush=True)
                        waiting = True
                    time.sleep(0.1)
            try:
                yield
            finally:
                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
        else:
            import fcntl
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                print(f"Waiting for the helper cache in {ready}", flush=True)
                fcntl.flock(handle, fcntl.LOCK_EX)
            yield


@contextmanager
def helper_window_library(library):
    if library is None:
        yield
        return
    previous = os.environ.get("LOOM_HOST_LIBRARY")
    os.environ["LOOM_HOST_LIBRARY"] = library
    try:
        yield
    finally:
        if previous is None:
            del os.environ["LOOM_HOST_LIBRARY"]
        else:
            os.environ["LOOM_HOST_LIBRARY"] = previous


def window_link_input(library):
    return [library, hashlib.sha256((Path(library) / "loom_gpui.lib").read_bytes()).hexdigest()]


def current_window_library(ready):
    try:
        record = json.loads((ready / "loom-app-host/window-library.json").read_text(encoding="utf-8"))
        if isinstance(record, list) and len(record) == 2 and isinstance(record[0], str):
            folder = Path(record[0])
            if folder.is_absolute() and record == window_link_input(record[0]) and (
                    hashlib.sha256((folder / "loom_gpui.dll.lib").read_bytes()).hexdigest() == record[1]):
                return record[0]
    except (OSError, ValueError):
        pass


def saved_window_library(ready):
    if SYSTEM != "Windows" or "LoomApps" not in HELPERS:
        return None
    if library := current_window_library(ready):
        return library
    sys.exit("--only-app needs the window library used by loom-app-host. Run build.py once without --only-app")


def build_helpers(output, jobs, ready=PACKAGE / ".build/helpers", *, libraries=HELPER_LIBRARIES, window=None):
    with helper_cache_lock(ready), helper_window_library(window):
        built = build_helpers_locked(output, jobs, ready, libraries)
        if window is not None and "LoomApps" in HELPERS:
            record = ready / "loom-app-host/window-library.json"
            linked = window_link_input(window)
            if override_changed(record, linked):
                record_override(record, linked)
        return built


def build_helpers_locked(output, jobs, ready, libraries):
    for script, name, sources, inside in libraries:
        rust_library(script, name, sources, inside=inside)
    build_ffmpeg(jobs)
    declared = set() if SYSTEM in ("Linux", "Windows") else None
    anyway = []
    with ThreadPoolExecutor(max_workers=1) as deferred:
        return build_helpers_fingerprinted(output, jobs, ready, declared, anyway, deferred)


def build_helpers_fingerprinted(output, jobs, ready, declared, anyway, deferred):
    observations = {}
    bridges = {}
    paths = {}
    known, usable, folders = fingerprints(LinkedSources(bundles=declared), ready, observations, deferred, bridges), bundles_ready(ready), set()
    bundles = ready / "bundles"
    reused = False
    for (package, name), one in known.items():
        if usable and is_ready(ready / name, name, one):
            reused = True
            continue
        if not folders:
            stamp.begin(bundles)
        bridge = bridges.get(name)
        if SYSTEM == "Windows" and name == "loom-app-host" and "LOOM_HOST_LIBRARY" in os.environ:
            bridge = [bridge, window_link_input(os.environ["LOOM_HOST_LIBRARY"])] if bridge is not False else False
        if not one and "LOOM_RUST_LIBRARY" in os.environ:
            bridge = False
        folders.add(build_helper(package, name, ready / name, jobs, bridge, paths))
        stamp.finish(ready / name, one)
        anyway += [] if one else [name]
    if folders:
        if not all(known.values()):
            declared = None
        sources = {file.name: file for folder in sorted(folders) for file in resource_bundles(folder) if declared is None or file.stem in declared}
        replace_all = SYSTEM == "Windows" and not reused
        for cached in resource_bundles(bundles):
            if replace_all or cached.name in sources or (declared is not None and cached.stem not in declared):
                shutil.rmtree(cached)
        for file in sources.values():
            shutil.copytree(file, bundles / file.name)
        stamp.finish(bundles, bundle_stamp(bundles))
    for name, record in observations.items():
        if not isinstance(record, dict):
            record, snapshots = record.result()
            if not exclusions_unchanged(snapshots):
                continue
        store_helper_fingerprint(ready / name, record)
    place_helpers(output, ready)
    if UNRECORDED and anyway:
        print(f"{', '.join(anyway)} were built again, and will be on every run, because nothing says what {', '.join(map(str, sorted(UNRECORDED)))} was built from. Remove it and run build.py once more", flush=True)
    return not anyway


def place_windows_bundles(output, ready):
    record = ready / ("placed-" + stamp.digest([], str(output.resolve())) + ".json")
    try:
        previous = json.loads(record.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        previous = {}
    previous = {Path(name): saved for name, saved in previous.items()} if isinstance(previous, dict) else {}
    bundles = ready / "bundles"

    def signature(file):
        info = file.stat()
        return [info.st_ino, info.st_size, info.st_mtime_ns]

    def unchanged(file):
        saved = previous.get(file.relative_to(output))
        return saved is not None and file.is_file() and file.resolve() == file.absolute() and signature(file) == saved

    def prepare_directory(source, names):
        path = Path(source).relative_to(bundles)
        if len(path.parts) > 1 and unchanged(output / path):
            (output / path).unlink()
        return ()

    def obsolete_tree(folder):
        if folder.resolve() != folder.absolute():
            raise IsADirectoryError(folder)
        children = list(folder.iterdir())
        if not children:
            raise IsADirectoryError(folder)
        for child in children:
            if child.is_dir():
                yield from obsolete_tree(child)
            elif unchanged(child):
                yield child
            else:
                raise IsADirectoryError(f"Cannot replace {folder}: {child} is not an unchanged helper resource")
        yield folder

    current = {}

    def copy(source, destination):
        file = Path(destination)
        if file.is_dir():
            for entry in list(obsolete_tree(file)):
                if entry.is_dir():
                    entry.rmdir()
                else:
                    entry.unlink()
        place_helper_file(Path(source), file)
        current[file.relative_to(output)] = signature(file)

    for bundle in resource_bundles(bundles):
        shutil.copytree(bundle, output / bundle.name, dirs_exist_ok=True, copy_function=copy, ignore=prepare_directory)
    for path in previous:
        if path in current or path.anchor or ".." in path.parts or len(path.parts) < 2:
            continue
        file = output / path
        if Path(path.parts[0]).suffix not in (".bundle", ".resources") or not unchanged(file):
            continue
        file.unlink()
        folder = file.parent
        while folder != output and not any(folder.iterdir()):
            folder.rmdir()
            folder = folder.parent
    pending = record.with_suffix(".tmp")
    pending.write_text(json.dumps({str(path): info for path, info in current.items()}), encoding="utf-8")
    pending.replace(record)


def place_helper_file(source, target):
    if target.is_file() and not target.is_symlink():
        old, new = target.stat(), source.stat()
        if (old.st_size, old.st_mode, old.st_mtime_ns) == (new.st_size, new.st_mode, new.st_mtime_ns):
            with source.open("rb") as ready, target.open("rb") as placed:
                chunk = min(new.st_size, 256 * 1024) or 1
                a, b = bytearray(chunk), bytearray(chunk)
                while size := ready.readinto(a):
                    if placed.readinto(b) != size or a != b:
                        break
                else:
                    return
    if SYSTEM == "Linux":
        with tempfile.TemporaryDirectory(dir=target.parent) as folder:
            pending = Path(folder) / target.name
            shutil.copy2(source, pending)
            pending.replace(target)
    else:
        shutil.copy2(source, target)


def helper_files():
    return [*resource_bundles(PACKAGE / ".build/helpers/bundles"), GRAMMARS]


def place_linux_bundles(output, ready):
    output, ready = output.resolve(), ready.resolve()
    bundles = ready / "bundles"
    relative = Path(os.path.relpath(bundles, output))
    current = {bundle.name for bundle in resource_bundles(bundles)}
    previous, dangling = set(), {}
    for link in output.iterdir():
        if link.suffix not in (".bundle", ".resources") or not link.is_symlink():
            continue
        target = link.readlink()
        if target == relative / link.name:
            if link.name not in current:
                link.unlink()
        elif target == bundles / link.name:
            link.unlink()
        elif target.is_absolute() and target.parts[-3:] == ("helpers", "bundles", link.name) and output.is_relative_to(ready.parent):
            scratch = target.parents[2]
            peer = scratch / link.relative_to(ready.parent)
            try:
                owned = peer.readlink() in (target, relative / link.name)
            except OSError:
                owned = False
            if owned or (link.name in current and not link.exists()):
                previous.add(target.parent)
                link.unlink()
            elif not link.exists():
                dangling[link] = target.parent
    for link, folder in dangling.items():
        if folder in previous:
            link.unlink()
    for name in current:
        link = output / name
        if not link.exists():
            if link.is_symlink():
                link.unlink()
            link.symlink_to(relative / name, target_is_directory=True)


def place_helpers(output, ready):
    if SYSTEM == "Linux":
        place_linux_bundles(output, ready)
    elif SYSTEM == "Windows":
        place_windows_bundles(output, ready)
    for names in HELPERS.values():
        for name in names:
            place_helper_file(ready / name / PROGRAM(name), output / PROGRAM(name))
    place_helper_file(GRAMMARS, output / GRAMMARS.name)
    if SYSTEM == "Windows":
        copy_swift_runtime(output)


def variables(engine: Path | str, library: Path | None = None, native_library: Path | None = None) -> dict[str, str]:
    folders = {"TELEGRAM_ENGINE": str(engine), "LOOM_HOST_LIBRARY": (library or LIBRARY).as_posix()}
    if native_library is not None and "CLIENT_NATIVE_LIBRARY" not in os.environ:
        folders["CLIENT_NATIVE_LIBRARY"] = native_library.as_posix()
    if SYSTEM == "Darwin":
        return folders
    calls = call_engine()
    return folders | {"CLIENT_CALLS_LIBRARY": calls.as_posix(), "VOICE_OPUS_LIBRARY": calls.parent.as_posix()}


def products(configuration, *flags, **options):
    return Path(run("swift", "build", "--configuration", configuration, *flags, "--show-bin-path", output=subprocess.PIPE, **options).strip())


@contextmanager
def short_folder(folder):
    if SYSTEM != "Windows":
        yield ["--scratch-path", folder]
        return
    from short_drive import short_drive
    folder = folder.resolve()
    folder.mkdir(parents=True, exist_ok=True)
    with short_drive(folder) as drive:
        yield ["--scratch-path", f"{drive}\\"]


OPTIONAL_RESOURCE_GLOBS = {
    "tgs": ("**/*.tgs",),
    "lottie": ("*.json", "*.tgs"),
    "audio": ("[!.]*",),
    "notifies": ("[!.]*",),
    "premium": ("[!.]*",),
    "sounds": ("[!.]*",),
}


def resources():
    found = [
        OFFICIAL_SKINS,
        *(file for folder, patterns in OPTIONAL_RESOURCE_GLOBS.items()
          for pattern in patterns for file in (ROOT / "Resources" / folder).glob(pattern)),
        *(ROOT / "Resources/data" / name for name in ("PhoneCountries.txt", "builtin-wallpaper-svg", "mime-types.txt", "countries")),
        ROOT / "Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_64.png",
    ]
    names = {}
    for file in found:
        key = file.name.casefold()
        if key in names:
            sys.exit(f"Duplicate resource name: {names[key]} and {file}")
        names[key] = file
    return found


def cargo_host(folder: Path) -> str:
    version = run("cargo", "-vV", cwd=folder, output=subprocess.PIPE)
    host = re.search(r"^host: (\S+)$", version, re.M)
    if not host:
        sys.exit(f"Cannot determine the native {SYSTEM} target from cargo -vV")
    return host[1]


def build_webkit(output: Path, jobs: int) -> None:
    folder = WINDOW.with_name("webkit")
    target = cargo_host(folder)
    run("cargo", "build", "--release", "--locked", "--jobs", jobs, "--target", target, "--target-dir", folder / "target", cwd=folder)
    program = folder / "target" / target / "release" / "loom-webkit"
    check_executable(program)
    target = output / program.name
    if not target.is_symlink() and target.is_file():
        with tempfile.TemporaryDirectory(dir=output) as scratch:
            pending = Path(scratch) / program.name
            pending.symlink_to(program)
            pending.replace(target)
    else:
        place(program, output)


def files(library, native_library):
    if SYSTEM != "Windows":
        return resources()
    calls = call_engine()
    return resources() + [
        library / "loom_gpui.dll", calls / "call_engine.dll", calls / "call_media.dll", *native_library.glob("*.dll"),
        *(ROOT / "core-xprojects" / name for name in ("loom-media/build/loom_media.dll", "tinyasr/build/windows/tinyasr.dll", "tlottie/build/tlottie.dll")),
    ]


def package_files(output):
    names = json.loads((output / "host-dlls.json").read_text(encoding="utf-8"))
    if not isinstance(names, list) or "loom_gpui.dll" not in names or not all(
        isinstance(name, str) and Path(name).name == name and name.lower().endswith(".dll") for name in names
    ):
        sys.exit(f"Invalid DLL list in {output}")
    return resources() + [output / name for name in names]


def place_resources(library, native_library, output):
    current = files(library, native_library)
    if SYSTEM != "Windows":
        names = {path.name for path in current}
        directory = ROOT / "Resources"
        previous = directory
        countries = output / "PhoneCountries.txt"
        if countries.is_symlink():
            source = Path(os.path.abspath(output / countries.readlink()))
            if source.parts[-3:] == ("Resources", "data", countries.name):
                previous = source.parent.parent
        for link in output.iterdir():
            if link.name in names or not link.is_symlink():
                continue
            target = Path(os.path.abspath(output / link.readlink()))
            if target.name != link.name:
                continue
            if previous != directory and target.is_relative_to(previous):
                relative = target.relative_to(previous)
            elif target.is_relative_to(directory) and not link.exists():
                relative = target.relative_to(directory)
            else:
                continue
            if len(relative.parts) < 2:
                continue
            patterns = OPTIONAL_RESOURCE_GLOBS.get(relative.parts[0], ())
            if any(relative.match(pattern.removeprefix("**/"))
                   and (pattern.startswith("**/") or len(relative.parts) == 2) for pattern in patterns):
                link.unlink()
    for path in current:
        place(path, output)
    if SYSTEM == "Windows":
        names = [file.name for file in current if file.suffix.lower() == ".dll"]
        (output / "host-dlls.json").write_text(json.dumps(names), encoding="utf-8")


def place_windows_skins(source, output):
    target = output / source.name
    record = output / "host-skins.json"
    suffixes = (".tgskin", ".tgskin.sig", ".compiled")

    def linked(path):
        return path.is_symlink() or path.resolve() != path.absolute() or (path.is_file() and path.stat().st_nlink != 1)

    def fingerprint(path):
        info = path.stat()
        return [info.st_ino, info.st_mtime_ns, hashlib.sha256(path.read_bytes()).hexdigest()]

    if linked(source) or linked(target) or linked(record):
        raise OSError(f"Cannot stage {source.name} through a link")
    try:
        previous = json.loads(record.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        previous = {}
    if not isinstance(previous, dict):
        previous = {}

    def check_directory(folder, names):
        directory = target / Path(folder).relative_to(source)
        for name in names:
            if linked(directory / name):
                raise OSError(f"Cannot stage linked resource {directory / name}")
        return ()

    current = {}

    def copy(src, dst):
        file, placed = Path(src), Path(dst)
        if placed.is_dir():
            raise IsADirectoryError(placed)
        managed = file.parent == source and file.name.endswith(suffixes) and not file.is_symlink()
        if managed and placed.is_file() and file.name in previous and fingerprint(placed) != previous[file.name]:
            if placed.read_bytes() != file.read_bytes():
                raise OSError(f"Cannot overwrite modified skin resource {placed}")
        place_helper_file(file, placed)
        if managed:
            current[file.name] = fingerprint(placed)

    shutil.copytree(source, target, dirs_exist_ok=True, copy_function=copy, ignore=check_directory)
    for file in target.iterdir():
        if not file.name.endswith(suffixes) or os.path.lexists(source / file.name):
            continue
        if not file.is_file() or linked(file):
            continue
        unsigned = file.name.endswith(".tgskin.sig") and file.stem in current
        if file.name in previous and previous[file.name] != fingerprint(file):
            if unsigned:
                raise OSError(f"Cannot remove modified signature {file}")
        elif unsigned or file.name in previous:
            file.unlink()
    if current == previous:
        return
    with tempfile.TemporaryDirectory(dir=output) as folder:
        pending = Path(folder) / record.name
        pending.write_text(json.dumps(current), encoding="utf-8")
        pending.replace(record)


def place(file, output):
    if SYSTEM != "Windows":
        target = output / file.name
        if target.is_symlink() and target.readlink() not in (file, Path(os.path.relpath(file, output))):
            target.unlink()
        if not os.path.lexists(target):
            target.symlink_to(file, target_is_directory=file.is_dir())
    elif file == OFFICIAL_SKINS:
        place_windows_skins(file, output)
    elif file.is_dir():
        shutil.copytree(file, output / file.name, dirs_exist_ok=True,
                        copy_function=lambda src, dst: place_helper_file(Path(src), Path(dst)))
    else:
        place_helper_file(file, output / file.name)


def copy_plane(output):
    plane = Path("Assets.xcassets/PlaneLogoPlain.dataset")
    source, target = ROOT / "Telegram-Mac" / plane, output.resolve() / plane
    if target.parent.is_symlink() or target.is_symlink() or target.resolve() != target:
        raise OSError(f"Cannot stage {plane} through a linked directory")
    if source.is_dir() and target.is_dir():
        if target.samefile(source):
            raise shutil.SameFileError(source, target)
        shutil.rmtree(target)
    shutil.copytree(source, target)


def copy_zoneinfo(output: Path) -> None:
    source = WINDOW.with_name("desktop") / "zoneinfo"
    target = output / source.name
    for name in ("zoneinfo64.res", "metaZones.res", "timezoneTypes.res", "windowsZones.res"):
        if not (source / name).is_file():
            raise FileNotFoundError(f"Cannot stage {source.name}: missing {source / name}")
    if target.is_symlink():
        raise OSError(f"Cannot stage {source.name} through a linked directory")
    target.mkdir(exist_ok=True)
    for file in source.iterdir():
        if file.is_file():
            place_helper_file(file, target / file.name)


def native_builds(engine):
    return [LIBRARY.parent, WINDOW.with_name("webkit") / "target", engine / "native/target", ROOT / "rust/app/build", ROOT / "rust/target", *ROOT.glob("core-xprojects/*/build")]


def bridge_inputs():
    value = os.environ.get("LOOM_RUST_LIBRARY")
    if value is None:
        return None
    if not Path(value).is_absolute():
        return False
    return native_link_inputs(library="loom_bridge", value=value)


def native_link_inputs(cargo_folder=None, *, library="client_native", value=None):
    """The linker search directory can live outside either source tree."""
    if value is None and library == "client_native":
        value = os.environ.get("CLIENT_NATIVE_LIBRARY")
    if value is None and cargo_folder is None:
        return None
    try:
        folder = (PACKAGE / value if value is not None else cargo_folder).resolve()
    except (OSError, RuntimeError):
        return False
    names = {"Linux": (f"lib{library}.so", f"lib{library}.a"),
             "Darwin": (f"lib{library}.dylib", f"lib{library}.a"),
             "Windows": (f"{library}.lib", f"lib{library}.a")}[SYSTEM]
    def metadata(info):
        return [info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns]

    files = []
    for name in names:
        file = folder / name
        try:
            with file.open("rb") as archive:
                before = metadata(os.fstat(archive.fileno()))
                digest = hashlib.sha256()
                for block in iter(lambda: archive.read(1024 * 1024), b""):
                    digest.update(block)
                if metadata(os.fstat(archive.fileno())) != before:
                    return False
            if os.name == "nt":
                with file.open("rb") as current:
                    current_metadata = metadata(os.fstat(current.fileno()))
            else:
                current_metadata = metadata(file.stat())
            if current_metadata != before:
                return False
            files.append([str(file.resolve()), before if value is not None else None, digest.hexdigest()])
        except FileNotFoundError:
            continue
        except OSError:
            return False
    return [str(folder), files] if files else False


def app_link_inputs(native, window):
    if SYSTEM == "Windows" and native is not False:
        return [native, window_link_input(window.as_posix())]
    return native


def override_changed(record, current):
    """SwiftPM does not track files found by -L/-l as incremental link inputs."""
    try:
        previous = json.loads(record.read_text(encoding="utf-8"))
    except FileNotFoundError:
        previous = None
    except (OSError, ValueError):
        previous = False
    return current is False or previous != current


def record_override(record, current):
    if current is None:
        record.unlink(missing_ok=True)
    else:
        pending = record.with_suffix(".tmp")
        pending.write_text(json.dumps(current), encoding="utf-8")
        pending.replace(record)


_UNREAD_OVERRIDE = object()


def inputs(options, engine, scratch, override=_UNREAD_OVERRIDE):
    if override is _UNREAD_OVERRIDE:
        override = native_link_inputs()
    settings = [str(scratch), options.configuration, options.sample_account]
    bridge = bridge_inputs()
    if bridge is False:
        return None
    if bridge is not None:
        settings.append(["loom_bridge", bridge])
    if override is not None:
        settings.append(override)
    services = options.services.resolve() if options.services else None
    if SYSTEM == "Darwin" and services:
        services = (services / XPC_SERVICES).resolve()
        settings.append(str(services))
    sources = [ROOT, engine, *([services] if services else []), SYSTEM_HEADERS]
    excluded = [scratch, WINDOW_WITH_APP.with_name("Cargo.lock"), *native_builds(engine), *OFFICIAL_SKINS.glob("*.tgskin*"), *OFFICIAL_SKINS.glob("*.compiled")]
    with ThreadPoolExecutor(max_workers=2) as pool:
        versions = pool.map(lambda tool: run(tool, "--version", output=subprocess.PIPE), ("swift", "rustc"))
        fingerprint = unchanged.inputs(sources, excluded, *settings,
                                      compilers=versions, generated_in=[OFFICIAL_SKINS, ROOT / "rust", ROOT / "rust/app", engine / "cache"])
        return fingerprint if override is not False else None


def main():
    parser = argparse.ArgumentParser(description="Builds Telegram for Linux or Windows, or for macOS in a window that gpui draws, from packages/ and prints where it is.")
    parser.add_argument("--engine", type=Path, default=os.environ.get("TELEGRAM_ENGINE"), help="the folder of tools/engine/stage.py (default: TELEGRAM_ENGINE)")
    parser.add_argument("--configuration", choices=("debug", "release"), default="debug")
    parser.add_argument("--jobs", type=int, default=default_jobs(), help="parallel jobs (default: CPUs available to this process if known)")
    parser.add_argument("--scratch", type=Path, default=PACKAGE / ".build", help="the build folder (default: .build)")
    parser.add_argument("--sample-account", action="store_true", help="a release build starts with --sample too, as tools/render-compare needs it")
    parser.add_argument("--services", type=Path, help="on macOS, a Telegram.app of the same commit, whose helper services decode photos, stickers and films here too")
    parser.add_argument("--unchecked", action="store_true", help="build also when the check at the start says that something is missing")
    parser.add_argument("--only-app", action="store_true", help="on Linux and Windows, take the helper programs of the last build and stop if their sources have changed")
    parser.add_argument("--test", action="store_true", help="also run the tests")
    options = parser.parse_args()
    if options.jobs < 1:
        parser.error("--jobs must be positive")
    if SYSTEM not in ("Linux", "Windows", "Darwin"):
        sys.exit("The window of this app is ready on Linux, Windows and macOS only")
    if SYSTEM == "Darwin" and options.services and not (options.services / XPC_SERVICES).is_dir():
        sys.exit(f"--services: missing directory {options.services / XPC_SERVICES}")
    unbuilt_calls = [CALL_ENGINE] if SYSTEM != "Darwin" and not calls_ready() else []
    unbuilt_ffmpeg = [FFMPEG] if not ffmpeg_ready() and not (options.only_app and SYSTEM == "Windows") else []
    if not options.unchecked:
        needs_patch = SYSTEM == "Linux" and shutil.which("patch") is None and not speech_library(build=False)
        requirements.check(ROOT, SYSTEM, options.engine, unbuilt_calls, unbuilt_ffmpeg, needs_patch=needs_patch)
    elif not options.engine:
        sys.exit("Stage the engine first: python3 -B tools/engine/stage.py <folder>, then pass --engine <folder>")
    target = os.environ.pop("CARGO_BUILD_TARGET", "")
    os.environ.pop("TELEGRAM_RUST_STANDALONE", None)
    if target and target != "host-tuple":
        host = cargo_host(WINDOW)
        if target != host:
            sys.exit(f"TelegramHost builds natively on {SYSTEM}: CARGO_BUILD_TARGET={target} does not match {host}")
    if SYSTEM != "Darwin" and not GRAMMARS.is_file():
        sys.exit(f"{GRAMMARS.name} colours the code in messages and is missing: git submodule update --init submodules/libprisma")
    engine, scratch = options.engine.resolve(), options.scratch.resolve()
    with helper_cache_lock(scratch / "helpers") if options.only_app and SYSTEM != "Darwin" else nullcontext():
        build_client(options, engine, scratch)


def build_client(options, engine, scratch):
    helpers, last = scratch / "helpers", scratch / "last-build.json"
    if SYSTEM == "Darwin":
        os.environ |= {"MACOSX_DEPLOYMENT_TARGET": mac.DEPLOYMENT, "LOOM_PORTABLE": "1", "CARGO_PROFILE_RELEASE_STRIP": "false"}
    override = native_link_inputs()
    if not options.test:
        before = inputs(options, engine, scratch, override)
        if ((program := unchanged.program(last, before))
                and helpers_can_run(helpers, Path(program).parent)
                and (SYSTEM != "Linux" or speech_library(build=False))):
            print(f"Nothing changed since the last build\n{program}")
            return
    if SYSTEM == "Linux" and not options.unchecked:
        if linker := requirements.swift_linker_problem():
            sys.exit(f"Telegram can't be built here yet:\n- {linker}\n--unchecked builds without this check")
    last.unlink(missing_ok=True)
    if options.only_app and SYSTEM != "Darwin":
        checked_window = check_helpers(helpers)
        calls = CALL_ENGINE / architecture()
        checked = stamp.saved(calls)
    native_library = engine_library(engine, options.jobs)
    library = window_library(options.jobs)
    if SYSTEM != "Darwin":
        call_engine(options.jobs)
        speech_library()
    folders, information = variables(engine, library, native_library), app_information(PACKAGE, options.configuration.capitalize())
    if options.only_app and SYSTEM != "Darwin":
        if checked_window is not None and (checked_window != folders["LOOM_HOST_LIBRARY"]
                                           or current_window_library(helpers) != checked_window):
            sys.exit("--only-app cannot reuse loom-app-host because the window library moved. Run build.py once without --only-app")
        current, unfinished = stamp.saved(calls), (calls / stamp.UNFINISHED).is_file()
        if current != checked or unfinished:
            first = f"Set {calls} aside and run" if not current and not unfinished and (calls / "SHA256SUMS").is_file() else "Run"
            sys.exit(f"--only-app cannot reuse the helpers because the call engine for {calls.name} changed during the build. {first} build.py once without --only-app")
    if SYSTEM == "Darwin":
        bash(BRIDGE[0])
    elif not options.only_app:
        rust_library(*BRIDGE)
    flags = ["--manifest-cache", "none", "--configuration", options.configuration, "--jobs", options.jobs, "-Xswiftc", "-D" + information["SOURCE"], *VISUAL_STUDIO]
    if SYSTEM == "Windows":
        shutil.copyfile(library / "loom_gpui.dll.lib", library / "loom_gpui.lib")
        flags += ["-Xlinker", windows_resource(PACKAGE, scratch, information)]
    elif SYSTEM == "Darwin":
        flags += [*mac.FLAGS, "-Xlinker", "-rpath", "-Xlinker", ROOT / "rust/app/build"]
    else:
        flags += ["-Xswiftc", "-use-ld=lld", "-Xlinker", "-z", "-Xlinker", "nostart-stop-gc", "-Xlinker", "-lfreetype", "-Xlinker", "-lfontconfig"]
    if options.sample_account:
        flags += ["-Xswiftc", "-DSAMPLE_ACCOUNT"]
    native_record = scratch / f"client-native-{options.configuration}.json"
    test_record = scratch / f"client-native-tests-{options.configuration}.json"
    linked = app_link_inputs(native_link_inputs(native_library) if override is None else override, library)
    relink = override_changed(native_record, linked)
    relink_tests = options.test and override_changed(test_record, linked)
    with short_folder(scratch) as short:
        if relink or relink_tests:
            target = products(options.configuration, *short, **folders)
            if relink:
                native_record.unlink(missing_ok=True)
                (target / PROGRAM("Telegram")).unlink(missing_ok=True)
            if relink_tests:
                test_record.unlink(missing_ok=True)
                tests = target / "TelegramHostPackageTests.xctest"
                if tests.is_dir():
                    tests = tests / "Contents/MacOS/TelegramHostPackageTests"
                tests.unlink(missing_ok=True)
                if SYSTEM == "Windows":
                    (target / "TelegramHostPackageTests.xctest.exe").unlink(missing_ok=True)
        build_app("swift", "build", *(["--build-tests"] if options.test else ["--product", "Telegram"]), *short, *flags, **folders)
    output = products(options.configuration, "--scratch-path", scratch, **folders)
    if linked is False or app_link_inputs(native_link_inputs(native_library), library) != linked:
        # A concurrent replacement must not certify this build's link inputs.
        linked = False
        before = None
    if (output / PROGRAM("Telegram")).is_file():
        record_override(native_record, linked)
    if options.test:
        record_override(test_record, linked)
    if SYSTEM != "Darwin":
        if options.only_app:
            place_helpers(output, helpers)
        elif not build_helpers(output, options.jobs, helpers, libraries=MEDIA_LIBRARIES,
                               window=folders["LOOM_HOST_LIBRARY"] if SYSTEM == "Windows" else None):
            before = None
    pack_skins(options, scratch, output)
    copy_data(ROOT, "Telegram-Mac/en.lproj/*", output)
    place_resources(library, native_library, output)
    if SYSTEM == "Linux":
        build_webkit(output, options.jobs)
    if SYSTEM in ("Linux", "Windows"):
        copy_zoneinfo(output)
    copy_plane(output)
    (output / "Info.plist").write_bytes(plistlib.dumps(information))
    program = mac.bundle(ROOT, output, library, resources(), "tests" if options.test else options.configuration, options.services) if SYSTEM == "Darwin" else output / PROGRAM("Telegram")
    if options.test and SYSTEM == "Darwin":
        for command in mac.tests(program, output):
            run(*command, **folders)
    elif options.test:
        with short_folder(scratch) as short:
            run("swift", "test", "--skip-build", *short, *flags, **folders)
    else:
        outputs = [output, *native_builds(engine), OFFICIAL_SKINS]
        if SYSTEM != "Darwin":
            outputs.append(helpers)
        unchanged.finish(last, before, outputs, program)
    print(program)


if __name__ == "__main__":
    main()
