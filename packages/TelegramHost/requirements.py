import io
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PYTHON = (3, 10)
SWIFT = (6, 2)
RUST = (1, 96, 1)
NOTHING = (0, 0)
SSH_FREE = "git -c url.https://github.com/.insteadOf=git@github.com: submodule update --init --"
TELEGRAM_IOS = "git clone --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios"
LLVM_TOOLS = ("llvm-ar-18", "llvm-nm-18", "llvm-ranlib-18", "llvm-strip-18", "llvm-objcopy-18")
FFMPEG_TOOLS = ("clang-18", "clang++-18", "ld.lld-18", *LLVM_TOOLS, "make", "meson", "nasm", "ninja", "perl")
CALL_TOOLS = (*FFMPEG_TOOLS, "cmake", "gperf", "pkg-config")
APP_TOOLS = ("cc", "nm")
WINDOWS_CALL_TOOLS = ("cmake", "make", "meson", "ninja")
WINDOWS_FFMPEG_TOOLS = ("make", "meson", "ninja")
TOOL_PACKAGES = {
    "cc": ("gcc", "gcc"),
    "clang-18": ("clang-18", "clang18"),
    "clang++-18": ("clang-18", "clang18"),
    "cmake": ("cmake", "cmake"),
    "git": ("git", "git"),
    "gperf": ("gperf", "gperf"),
    "ld.lld-18": ("lld-18", "lld18"),
    **dict.fromkeys(LLVM_TOOLS, ("llvm-18", "llvm18")),
    "make": ("make", "make"),
    "meson": ("meson", "meson"),
    "nasm": ("nasm", "nasm"),
    "ninja": ("ninja-build", "ninja-build"),
    "nm": ("binutils", "binutils"),
    "patch": ("patch", "patch"),
    "perl": ("perl", "perl"),
    "pkg-config": ("pkg-config", "pkgconf-pkg-config"),
}
APP_LIBRARIES = {
    "alsa": ("libasound2-dev", "alsa-lib-devel"),
    "fontconfig": ("libfontconfig-dev", "fontconfig-devel"),
    "freetype2": ("libfreetype-dev", "freetype-devel"),
    "webkit2gtk-4.1 >= 2.40": ("libwebkit2gtk-4.1-dev", "webkit2gtk4.1-devel"),
    "xkbcommon": ("libxkbcommon-dev", "libxkbcommon-devel"),
    "xkbcommon-x11": ("libxkbcommon-x11-dev", "libxkbcommon-x11-devel"),
    "xcb": ("libxcb1-dev", "libxcb-devel"),
    "zlib": ("zlib1g-dev", "zlib-ng-compat-devel"),
}
CALL_LIBRARIES = {
    "libpulse": ("libpulse-dev", "pulseaudio-libs-devel"),
    "libpipewire-0.3": ("libpipewire-0.3-dev", "pipewire-devel"),
    "glib-2.0": ("libglib2.0-dev", "glib2-devel"),
    "gbm": ("libgbm-dev", "mesa-libgbm-devel"),
    "libdrm": ("libdrm-dev", "libdrm-devel"),
    "egl": ("libegl-dev", "libglvnd-devel"),
    "gl": ("libgl-dev", "libglvnd-devel"),
    "x11": ("libx11-dev", "libX11-devel"),
    "xcomposite": ("libxcomposite-dev", "libXcomposite-devel"),
    "xdamage": ("libxdamage-dev", "libXdamage-devel"),
    "xext": ("libxext-dev", "libXext-devel"),
    "xfixes": ("libxfixes-dev", "libXfixes-devel"),
    "xrandr": ("libxrandr-dev", "libXrandr-devel"),
    "xtst": ("libxtst-dev", "libXtst-devel"),
}


def answer(*command):
    try:
        done = subprocess.run(command, capture_output=True, text=True)
    except OSError:
        return None
    return done.stdout if done.returncode == 0 else None


def check_version(tool, pattern, least, install, problems, hints):
    wanted = ".".join(map(str, least))
    if shutil.which(tool) is None:
        problems.append(f"{tool} is not on PATH: install {wanted} or newer {install}")
        return
    found = re.search(pattern, answer(tool, "--version") or "")
    if not found:
        problems.append(f"`{tool} --version` fails: install {wanted} or newer {install}")
    elif tuple(map(int, found.groups())) < least:
        hints.append(f"{tool} is {'.'.join(found.groups())}, the build is made for {wanted} or newer: {install}")


def swift_linker_problem():
    swift = shutil.which("swift")
    if swift is None:
        return None
    try:
        # SwiftPM can choose a different linker search path than a standalone swiftc.
        with tempfile.TemporaryDirectory(prefix="telegram-lld-") as directory:
            probe = Path(directory)
            (probe / "Package.swift").write_text(
                '// swift-tools-version: 6.0\nimport PackageDescription\n'
                'let package = Package(name: "Probe", targets: [.executableTarget(name: "Probe", path: ".")])\n',
                encoding="utf-8",
            )
            (probe / "main.swift").write_text("", encoding="utf-8")
            command = [swift, "build", "--package-path", probe, "--manifest-cache", "none",
                       "--cache-path", probe / ".cache", "--config-path", probe / ".config",
                       "--security-path", probe / ".security", "--jobs", "1",
                       "--configuration", "release", "-Xswiftc", "-use-ld=lld"]
            result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        return "Swift linker check timed out after 120 seconds: check the Swift toolchain and linker"
    except OSError as error:
        return f"Swift linker check could not run: {error}"
    if result.returncode:
        lines = (result.stdout + result.stderr).splitlines()
        linker = next((line.split("clang: error:", 1)[1].strip()
                       for line in lines if "clang: error:" in line and "-fuse-ld=lld" in line), None)
        if linker:
            return f"Swift could not link with -use-ld=lld ({linker}): make ld.lld available to the Swift toolchain"
        detail = next((line for line in reversed(lines) if "error:" in line), f"exit status {result.returncode}")
        return f"Swift linker check failed: {detail}"
    return None


def distribution():
    try:
        return platform.freedesktop_os_release()
    except (AttributeError, OSError):
        return {}


def install_command(packages: list[tuple[str, str]], release: dict[str, str]) -> str | None:
    family = {release.get("ID", ""), *release.get("ID_LIKE", "").split()}
    if family & {"fedora", "rhel"}:
        return "sudo dnf install " + " ".join(sorted({dnf for _, dnf in packages}))
    if family & {"debian", "ubuntu"}:
        return "sudo apt-get install " + " ".join(sorted({apt for apt, _ in packages}))
    return None


def linux_problems(tools, libraries):
    problems, packages = [], []
    if shutil.which("rustup") is None:
        problems.append("rustup is not on PATH: the animation library takes its own Rust toolchain with it, install it from https://rustup.rs")
    missing = [tool for tool in tools if shutil.which(tool) is None]
    if missing:
        problems.append(f"missing programs: {', '.join(missing)}")
        packages += [TOOL_PACKAGES[tool] for tool in missing]
    if shutil.which("pkg-config") is None:
        missing = list(libraries)
        problems.append("pkg-config is not on PATH; after installing it, check development files for: " + ", ".join(missing))
        packages.append(TOOL_PACKAGES["pkg-config"])
    else:
        missing = []
        to_check = libraries
        if len(libraries) > 1:
            try:
                result = subprocess.run(["pkg-config", "--exists", *libraries], capture_output=True)
                if result.returncode == 0:
                    to_check = ()
            except OSError:
                pass
        for name in to_check:
            try:
                result = subprocess.run(["pkg-config", "--exists", name], capture_output=True)
                if result.returncode == 1:
                    missing.append(name)
                else:
                    result.check_returncode()
            except (OSError, subprocess.CalledProcessError) as error:
                problems.append(f"pkg-config could not check {name}: {error}")
                break
        if missing:
            problems.append(f"missing development files: {', '.join(missing)}")
    packages += [libraries[name] for name in missing]
    if packages:
        release = distribution()
        command = install_command(packages, release)
        if command:
            problems.append(f"install them with: {command}")
        if (release.get("ID"), release.get("VERSION_ID")) == ("debian", "12") and any(apt.endswith("-18") for apt, _ in packages):
            problems.append("Debian 12 has no LLVM 18: add it from https://apt.llvm.org first")
    return problems


def windows_link_problems(root):
    if not (root / ".git").exists():
        return []
    def git(*args, data=None):
        try:
            result = subprocess.run(["git", "-C", str(root), *args], input=data, capture_output=True)
            return result.stdout if result.returncode == 0 else None
        except OSError:
            return None
    entries = git("ls-files", "--stage", "-z", "--", "packages")
    if entries is None:
        return []
    candidates = []
    for entry in entries.split(b"\0"):
        if not entry.startswith(b"120000 "):
            continue
        meta, name = entry.split(b"\t", 1)
        _, oid, stage = meta.split()
        name = os.fsdecode(name)
        if stage != b"0" or not name.endswith(".swift") or "Tests" in name.split("/") or name == "packages/InlineStickerLayer/Sources/InlineStickersShare/InlineStickersContext.swift":
            continue
        path = root / name
        try:
            if path.is_symlink() or not path.is_file() or not path.resolve().is_relative_to(root.resolve()):
                continue
            candidates.append((name, oid))
        except OSError:
            continue
    if not candidates:
        return []
    request = b"".join(oid + b"\n" for _, oid in candidates)
    objects = io.BytesIO(git("cat-file", "--batch", data=request) or b"")
    broken = []
    for name, oid in candidates:
        header = objects.readline().split()
        if len(header) != 3:
            continue
        target = objects.read(int(header[2]))
        objects.read(1)
        path = root / name
        try:
            if header[:2] == [oid, b"blob"] and target and path.stat().st_size == len(target) and path.read_bytes() == target:
                broken.append(name)
        except OSError:
            continue
    return [f"Git checked out Swift symlinks as plain target names: {', '.join(broken)}. Use a checkout with working symlinks, or materialize the intended source files before building."] if broken else []


def mac_libraries():
    manifest = (Path(__file__).resolve().parents[1] / "TelegramCallsCore/Package.swift").read_text(encoding="utf-8")
    calls = re.findall(r'\("(\S+)", "(\S+)"\)', manifest.partition("let coreLibraries")[2].partition("\n]")[0])
    return [*(f"core-xprojects/{folder}/lib{name}.a" for folder, name in calls), "core-xprojects/speech-native/build/libtelegram_speech.a",
            "submodules/tgcalls/SharedHeaders/webrtc", "third-party/widget-sandbox/packages/nova-engine/NovaEngineFFI.xcframework"]


def checkout_problems(root, system, engine_staged, calls_needed, ffmpeg_needed):
    compiles_calls = calls_needed or system == "Darwin"
    needed = {"packages/Loom": "packages/Loom/Devkit/gpui/Cargo.toml", "third-party/widget-sandbox": "third-party/widget-sandbox/Package.swift"}
    if system in ("Linux", "Windows"):
        needed["submodules/tlottie"] = "submodules/tlottie/Cargo.toml"
        needed["submodules/tinyasr"] = "submodules/tinyasr/Cargo.toml"
        needed["submodules/libprisma"] = "submodules/libprisma/libprisma/grammars.dat"
    if calls_needed:
        needed["submodules/tg_owt"] = "submodules/tg_owt/CMakeLists.txt"
    if compiles_calls:
        needed["submodules/tgcalls"] = "submodules/tgcalls/tgcalls"
    missing = [name for name, path in needed.items() if not (root / path).exists()]
    if compiles_calls and "submodules/tg_owt" not in missing:
        if not (root / "submodules/tg_owt/src/api/audio_codecs/audio_decoder_factory.h").is_file():
            missing.append("submodules/tg_owt")
    problems = [f"not checked out: {', '.join(missing)}. No SSH key is needed with: {SSH_FREE} {' '.join(missing)}"] if missing else []
    ios = root / "submodules/telegram-ios"
    engine = ios / "third-party/mtproto-engine"
    missing_toolchain = system in ("Linux", "Windows") and not (engine / "rust-toolchain.toml").is_file()
    if (not engine_staged or compiles_calls or ffmpeg_needed or missing_toolchain) and not (ios / "submodules").is_dir():
        problems.append(f"not checked out: submodules/telegram-ios. Its pinned commit is not public, take: {TELEGRAM_IOS}")
    absent = []
    if missing_toolchain or (not engine_staged and not (engine / "Cargo.toml").is_file()):
        absent.append("third-party/mtproto-engine")
    if compiles_calls and not (ios / "third-party/td/td/CMakeLists.txt").is_file():
        absent.append("third-party/td/td")
    if absent:
        problems.append(f"not checked out in telegram-ios: {', '.join(absent)}: git -C submodules/telegram-ios submodule update --init -- {' '.join(absent)}")
    if system == "Windows":
        problems += windows_link_problems(root)
    return problems


def windows_arch():
    return "arm64" if platform.machine().lower() in ("arm64", "aarch64") else "x64"


def interrupted_builds(folders, system):
    arch = windows_arch()
    def remove(path):
        return f'rmdir /s /q "{path}"' if system == "Windows" else f"rm -r {shlex.quote(path)}"
    problems = []
    for folder in folders:
        output = folder / arch
        if not output.exists():
            continue
        if system == "Linux" and (output / "stamp").is_file() and not (output / "unfinished").exists():
            problems.append(f"{output} has a completed build stamp but is missing required outputs; inspect the cache before rebuilding")
        else:
            problems.append(f"{output} is left from a build that stopped before its end, remove it: {remove(str(output))}")
    return problems


def windows_sdk_problems():
    if os.environ.get("SDKROOT") or shutil.which("swift") is None:
        return []
    try:
        with tempfile.TemporaryDirectory(prefix="telegram-swift-sdk-") as folder:
            Path(folder, "Package.swift").write_text(
                '// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "Probe")\n', encoding="utf-8")
            probe = subprocess.run(["swift", "package", "--package-path", folder, "--manifest-cache", "none", "dump-package"],
                                   capture_output=True, encoding="utf-8", errors="replace", timeout=20)
    except (OSError, subprocess.TimeoutExpired):
        return []
    if probe.returncode and "unable to load standard library" in probe.stderr:
        return ["Swift cannot load its Windows standard library: set SDKROOT to the installed Windows.sdk directory and run the build again"]
    return []


def check(root, system, engine, unbuilt_calls, unbuilt_ffmpeg, *, needs_patch=False):
    problems, hints = [], []
    unfinished = bool(engine) and (engine / "cache/unfinished").exists()
    engine_staged = bool(engine) and not unfinished and (engine / "Package.swift").is_file() and (engine / "native/Cargo.toml").is_file()
    if engine_staged:
        try:
            manifest = (engine / "Package.swift").read_text(encoding="utf-8")
        except (OSError, UnicodeError) as error:
            problems.append(f"cannot read {engine / 'Package.swift'}: {error}")
        else:
            match = re.search(r'^let servicesPackage = "((?:[^"\\\n]|\\.)+)"$', manifest, re.MULTILINE)
            def unescape(escape):
                return escape[1] or chr(int(escape[2], 16))
            services = Path(re.sub(r'\\(?:(["\\])|u\{([1-9a-f][0-9a-f]{0,3})\})', unescape, match[1])) if match else None
            expected = (root / "packages/PlatformServices").resolve()
            if services and services.is_absolute() and services.resolve() != expected:
                problems.append(f"the engine uses {services} but this checkout uses {expected}. "
                                "Run tools/engine/stage.py from this checkout and pass its output folder to --engine")
    if not engine_staged and sys.version_info < PYTHON:
        hints.append(f"Python is {platform.python_version()}, tools/engine/stage.py is made for {'.'.join(map(str, PYTHON))} or newer")
    if shutil.which("git") is None:
        problems.append("git is not on PATH: install Git")
    check_version("swift", r"Swift version (\d+)\.(\d+)", SWIFT, "from https://swift.org/install", problems, hints)
    if system == "Windows":
        problems += windows_sdk_problems()
    check_version("cargo", r"cargo (\d+)\.(\d+)\.(\d+)", RUST, "from https://rustup.rs", problems, hints)
    if system == "Linux":
        tools = dict.fromkeys([*APP_TOOLS, *(FFMPEG_TOOLS if unbuilt_ffmpeg else ()), *(CALL_TOOLS if unbuilt_calls else ())])
        if platform.machine().lower() in ("arm64", "aarch64"):
            tools.pop("nasm", None)
        if needs_patch:
            tools["patch"] = None
        libraries = APP_LIBRARIES | (CALL_LIBRARIES if unbuilt_calls else {})
        problems += linux_problems(tools, libraries)
    if system == "Windows" and (unbuilt_calls or unbuilt_ffmpeg):
        wanted = [*(WINDOWS_CALL_TOOLS if unbuilt_calls else ()), *(WINDOWS_FFMPEG_TOOLS if unbuilt_ffmpeg else ()), *(("nasm",) if windows_arch() == "x64" else ())]
        missing = [tool for tool in dict.fromkeys(wanted) if shutil.which(tool) is None]
        if missing:
            guides = " and ".join([*(["core-xprojects/calls/README.md"] if unbuilt_calls else ()), *(["core-xprojects/ffmpeg/README.md"] if unbuilt_ffmpeg else ())])
            problems.append(f"put {', '.join(missing)} on PATH, see {guides}")
    problems += checkout_problems(root, system, engine_staged, bool(unbuilt_calls), bool(unbuilt_ffmpeg))
    if system == "Darwin":
        if unbuilt := [path for path in mac_libraries() if not (root / path).exists()]:
            problems.append(f"the native libraries for macOS are not built, such as {unbuilt[0]}: follow steps 1 to 3 of INSTALL.md")
    if system in ("Linux", "Windows"):
        problems += [f"{folder} has a space in it, where FFmpeg and the call library don't build: move the checkout to a path without spaces" for folder in [*unbuilt_ffmpeg, *unbuilt_calls] if " " in str(folder)][:1]
    problems += interrupted_builds([*unbuilt_calls, *(unbuilt_ffmpeg if system != "Windows" else ())], system)
    if unfinished:
        python, folder = ("python", f'"{engine}"') if system == "Windows" else ("python3", shlex.quote(str(engine)))
        problems.append(f"engine staging did not finish. Run {python} -B tools/engine/stage.py {folder}")
    elif not engine_staged:
        problems.append("the engine is not staged: python3 -B tools/engine/stage.py <folder>, then pass --engine <folder>")
    for hint in hints:
        print(f"Note: {hint}", file=sys.stderr)
    if problems:
        sys.exit("Telegram can't be built here yet:\n" + "\n".join(f"- {problem}" for problem in problems) + "\n--unchecked builds without this check")
