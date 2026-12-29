import argparse
import hashlib
import os
import platform
import re
import shlex
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import stamp

REPO = HERE.parent.parent
PROJECTS = REPO / "core-xprojects"
IOS = REPO / "submodules/telegram-ios"
PATCH = HERE / "calls.patch"
SUBMODULES = ("submodules/tg_owt", "submodules/tgcalls")
ENGINE = tuple(REPO / "packages" / name for name in ("TelegramCallsCore/Sources/CCallEngine", "TelegramCallsCore/Tests/CCallEngineTests", *(f"CallsMediaIsolation/{part}" for part in ("Sources/CCallMedia", "Sources/CCallParts", "audio", "channel", "include", "remote"))))
WINDOWS_ONLY = {"calls_windows.py", "opus.py", "windows", "windows.cmake"}
MACHINES = {"x64": "x86_64", "arm64": "aarch64"}
PKG_CONFIG_VARIABLES = ("PKG_CONFIG_LIBDIR", "PKG_CONFIG_PATH", "PKG_CONFIG_SYSROOT_DIR")
LLVM_TOOLS = ("llvm-ar-18", "llvm-nm-18", "llvm-ranlib-18", "llvm-strip-18", "llvm-objcopy-18")
TOOLS = {
    "clang-18": "clang-18",
    "clang++-18": "clang-18",
    "ld.lld-18": "lld-18",
    **dict.fromkeys(LLVM_TOOLS, "llvm-18"),
    "ninja": "ninja-build",
    **{name: name for name in ("cmake", "git", "gperf", "make", "meson", "nasm", "perl", "pkg-config")},
}

PINS = {
    "openssl": PROJECTS / "openssl/OpenSSLEncryption/build.sh",
    "opus": PROJECTS / "libopus/libopus/build.sh",
    "ffmpeg": PROJECTS / "ffmpeg/ffmpeg/build.sh",
}
FFMPEG = ("opus", "vpx", "openh264", "dav1d", "ffmpeg")
FFMPEG_TOOLS = {"clang-18", "clang++-18", "ld.lld-18", *LLVM_TOOLS, "make", "meson", "nasm", "ninja", "perl"}
PORTABLE_CODECS = {"alac_at": "alac", "gsm_ms_at": "gsm_ms", "aac_at": "aac"}
DOWNLOADS = {"openssl": PROJECTS / "openssl", "opus": IOS / "third-party/opus"}
TREES = {
    "vpx": PROJECTS / "libvpx/source",
    "openh264": PROJECTS / "OpenH264/source",
    "dav1d": PROJECTS / "dav1d/source",
    "jpeg": IOS / "third-party/mozjpeg/mozjpeg",
    "ffmpeg": IOS / "submodules/ffmpeg/Sources/FFMpeg/ffmpeg-{version}",
    "tde2e": IOS / "third-party/td/td",
}
RECIPES = {
    "openssl": [
        "perl Configure linux-{machine} no-shared no-module no-tests no-apps no-docs no-autoload-config --prefix=/var/empty/openssl --openssldir=/var/empty/openssl",
        "make -j{jobs} build_libs",
    ],
    "opus": [
        "./configure --host={target} --disable-shared --enable-static --with-pic --disable-extra-programs --disable-doc --disable-asm --enable-intrinsics --enable-dred 'CFLAGS=-Os -DNDEBUG -DUSE_WEIGHTS_FILE'",
        "make -j{jobs}",
    ],
    "vpx": [
        "./configure --target={vendor}-linux-gcc --enable-pic --disable-examples --disable-unit-tests --disable-tools --disable-docs --enable-vp8 --enable-vp9 --enable-vp9-highbitdepth --size-limit=8192x8192",
        "make -j{jobs}",
    ],
    "openh264": ["make -j{jobs} OS=linux ARCH={vendor} 'CC={c}' 'CXX={cxx}' AR=llvm-ar-18 libopenh264.a"],
    "dav1d": [
        "meson setup build --cross-file=../machine.ini --buildtype=release --default-library=static -Denable_tools=false -Denable_tests=false",
        "ninja -C build -j{jobs}",
    ],
    "jpeg": [
        "cmake {toolchain} -B build -DENABLE_SHARED=FALSE -DWITH_TURBOJPEG=FALSE -DPNG_SUPPORTED=FALSE -DWITH_JPEG8=1 -DCMAKE_POLICY_VERSION_MINIMUM=3.5",
        "ninja -C build -j{jobs} jpeg-static",
    ],
    "ffmpeg": [
        "./configure --enable-cross-compile --target-os=linux --arch={machine} '--cc={c}' --host-cc=clang-18 --ar=llvm-ar-18 --nm=llvm-nm-18 --ranlib=llvm-ranlib-18 --strip=llvm-strip-18"
        " --pkg-config=./codecs-pkg-config --enable-pic --enable-pthreads --enable-safe-bitstream-reader {formats}",
        "make -j{jobs}",
    ],
    "tde2e": [
        "cmake -G Ninja -B generated -DCMAKE_C_COMPILER=clang-18 -DCMAKE_CXX_COMPILER=clang++-18 -DTD_GENERATE_SOURCE_FILES=ON -DTDUTILS_MIME_TYPE=OFF",
        "ninja -C generated -j{jobs} tl_generate_common",
        "cmake {toolchain} -B build -DOPENSSL_FOUND=1 -DOPENSSL_INCLUDE_DIR={openssl_include} -DTDUTILS_MIME_TYPE=OFF -DCMAKE_CXX_FLAGS={cxx_flags}",
        "ninja -C build -j{jobs} tde2e",
    ],
}
TOOLCHAIN = (
    "-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR={machine} -DCMAKE_AR={ar} -DCMAKE_RANLIB={ranlib} -DCMAKE_OBJCOPY={objcopy}"
    " -DCMAKE_C_COMPILER=clang-18 -DCMAKE_CXX_COMPILER=clang++-18 -DCMAKE_C_COMPILER_TARGET={target} -DCMAKE_CXX_COMPILER_TARGET={target} -DCMAKE_CROSSCOMPILING_EMULATOR={emulator}"
)
MACHINE_FILE = """[binaries]
c = ['clang-18', '--target={target}']
ar = 'llvm-ar-18'
strip = 'llvm-strip-18'
nasm = 'nasm'
[host_machine]
system = 'linux'
cpu_family = '{machine}'
cpu = '{machine}'
endian = 'little'
"""
ARCHIVES = {
    "openssl": ("libssl.a", "libcrypto.a"),
    "opus": (".libs/libopus.a",),
    "vpx": ("libvpx.a",),
    "openh264": ("libopenh264.a",),
    "dav1d": ("build/src/libdav1d.a",),
    "jpeg": ("build/libjpeg.a",),
    "ffmpeg": ("libavformat/libavformat.a", "libavcodec/libavcodec.a", "libswresample/libswresample.a", "libavutil/libavutil.a"),
    "tde2e": ("build/tde2e/libtde2e.a", "build/tdutils/libtdutils.a"),
}
HEADERS = {
    "openssl": "openssl/include/openssl",
    "opus": "opus/include",
    "third_party/opus/src/include": "opus/include",
    "third_party/libvpx/source/libvpx/vpx": "vpx/vpx",
    "third_party/openh264/src/codec/api/wels": "openh264/codec/api/wels",
    "third_party/dav1d/libdav1d/include/dav1d": "dav1d/include/dav1d",
    "td/e2e": "tde2e/tde2e/td/e2e",
    "jconfig.h": "jpeg/build/jconfig.h",
    **{name: f"jpeg/{name}" for name in ("jerror.h", "jmorecfg.h", "jpeglib.h")},
    **{name: f"ffmpeg/{name}" for name in ("libavcodec", "libavformat", "libavutil", "libswresample")},
}
FFMPEG_HEADER_LIST = "HEADERS"
FFMPEG_LICENCES = {"ffmpeg": "ffmpeg/COPYING.LGPLv2.1", "opus": "opus/COPYING", "vpx": "vpx/LICENSE", "openh264": "openh264/LICENSE", "dav1d": "dav1d/COPYING"}
STUB = re.compile(r"(\w[\w ]*?[ *]+)(pw_\w+|X\w+)\((.*)\);")


def run(*command, cwd=None, **options):
    return subprocess.run([str(part) for part in command], cwd=cwd, check=True, **options)


def pinned(name):
    values = dict(re.findall(r'^\s*(\w+)="([\w.]+)"$', PINS[name].read_text(), re.M))
    return next(value for key, value in values.items() if key.endswith("_VERSION")), values.get("SOURCE_ARCHIVE_SHA256")


def ffmpeg_formats():
    flags = shlex.split(re.search(r'^CONFIGURE_FLAGS="([^"]*)"', PINS["ffmpeg"].read_text(), re.M)[1])
    shared = [flag for flag in flags if re.match(r"--enable-(av\w+|swresample|lib\w+|bsf=|decoder=|demuxer=|encoder=|muxer=|parser=|protocol=)", flag)]
    names = re.compile("|".join(PORTABLE_CODECS))
    chosen = [names.sub(lambda name: PORTABLE_CODECS[name[0]], flag) for flag in shared]
    return " ".join(["--disable-all", "--disable-everything", "--disable-autodetect", "--disable-doc", "--disable-debug", *chosen, "--enable-libopenh264", "--enable-encoder=libopenh264", "--enable-bsf=hevc_mp4toannexb", "--enable-zlib"])


def unpack(archive, checksum, target):
    if hashlib.sha256(archive.read_bytes()).hexdigest() != checksum:
        sys.exit(f"{archive} is not the archive that the build for macOS pins")
    with tarfile.open(archive) as contents:
        contents.extractall(target.parent, **({"filter": "data"} if hasattr(tarfile, "data_filter") else {}))
    (target.parent / archive.name.removesuffix(".tar.gz")).rename(target)


def stubs(template, signatures):
    pointers, functions, loads, libraries, library = [], [], [], [], "library"
    for line in signatures.splitlines():
        if found := re.fullmatch(r"// ((lib\w+)\.so\.\d+)", line):
            library = found[2]
            libraries.append(f'    void *{library} = dlopen("{found[1]}", RTLD_LAZY | RTLD_GLOBAL);\n')
        elif found := STUB.fullmatch(line):
            result, name, parameters = found.groups()
            arguments = ", ".join(re.search(r"(\w+)(?:\[\])?$", parameter)[1] for parameter in parameters.split(",") if parameter)
            pointers.append(f"{result}(*{name}_pointer)({parameters});\n")
            functions.append(f"{result}{name}({parameters}) {{\n    return {name}_pointer({arguments});\n}}\n")
            loads.append(f'load({library}, "{name}", {name}_pointer)')
    text = (HERE / template).read_text()
    for name, value in {"POINTERS": "".join(pointers), "FUNCTIONS": "".join(functions), "LOADS": " &&\n        ".join(loads), "LIBRARIES": "".join(libraries)}.items():
        text = text.replace(f"@{name}@", value)
    return text


def native(arch):
    return platform.machine() == MACHINES[arch]


def values(arch, jobs, output):
    machine = MACHINES[arch]
    target = f"{machine}-linux-gnu"
    known = {"machine": machine, "target": target, "vendor": "arm64" if arch == "arm64" else machine, "jobs": jobs, "output": output, "c": f"clang-18 --target={target}", "cxx": f"clang++-18 --target={target}", "pkgconfig": HERE / "pkg-config", "formats": ffmpeg_formats()}
    tools = {name: shlex.quote(shutil.which(f"llvm-{name}-18") or "") for name in ("ar", "ranlib", "objcopy")}
    is_native = native(arch)
    emulator = "" if is_native else shutil.which(f"qemu-{machine}-static") or ""
    return known | {"native": is_native, "toolchain": TOOLCHAIN.format(**known, **tools, emulator=shlex.quote(emulator))}


def commands(name, known):
    if name == "tde2e":
        output = Path(known["output"])
        compiler_flag = f"-ffile-prefix-map={shlex.quote(str(output))}=."
        known = known | {
            "openssl_include": shlex.quote(str(output / "build/openssl/include")),
            "cxx_flags": shlex.quote(compiler_flag),
        }
    build = [shlex.split(line.format(**known)) for line in RECIPES[name]]
    if name == "opus" and not known["native"]:
        build[0].append(f"--build={platform.machine()}-linux-gnu")
    if name == "ffmpeg":
        return [["cp", str(known["pkgconfig"]), "codecs-pkg-config"], *build]
    return build


def digests(names, own, *options):
    trees = [Path(str(TREES[name]).format(version=pinned(name)[0] if name in PINS else "")) for name in names if name in TREES]
    whole = [*(REPO / name for name in SUBMODULES), IOS / "third-party/rnnoise"] if "tde2e" in names else []
    libraries = stamp.digest([*own, *trees, *whole], names, [pinned(name) for name in names if name in PINS], *options)
    return (libraries, stamp.digest(ENGINE)) if whole else (libraries,)


def own_files(others):
    return sorted(path for path in HERE.iterdir() if path.name not in others)


def clean_environment(output, known):
    kept = {name: os.environ[name] for name in ("HOME", "PATH", "TMPDIR", *PKG_CONFIG_VARIABLES) if name in os.environ}
    if not known["native"]:
        kept.setdefault("PKG_CONFIG_LIBDIR", f"/usr/lib/{known['target']}/pkgconfig:/usr/share/pkgconfig")
    return kept | {
        "LC_ALL": "C.UTF-8", "TZ": "UTC", "SOURCE_DATE_EPOCH": "315532800", "GIT_CEILING_DIRECTORIES": str(output),
        "CC": known["c"], "CXX": known["cxx"], "LDFLAGS": "-fuse-ld=lld-18", "AR": "llvm-ar-18", "NM": "llvm-nm-18", "RANLIB": "llvm-ranlib-18",
        "CALLS_CXX_LIBRARIES": "-lstdc++",
    }


def check(arch: str, names: tuple[str, ...] = tuple(RECIPES)) -> None:
    missing = {
        tool: package
        for tool, package in TOOLS.items()
        if ("tde2e" in names or tool in FFMPEG_TOOLS)
        and (tool != "nasm" or arch == "x64") and shutil.which(tool) is None
    }
    emulator = f"qemu-{MACHINES[arch]}-static"
    if "tde2e" in names and not native(arch) and shutil.which(emulator) is None:
        missing[emulator] = "qemu-user-static"
    if missing:
        sys.exit(f"missing programs: {', '.join(missing)}; install {' '.join(sorted(set(missing.values())))}")
    if not DOWNLOADS["opus"].is_dir():
        sys.exit(f"check out {IOS.relative_to(REPO).as_posix()} as core-xprojects/calls/README.md says")
    if "tde2e" not in names:
        return
    status = run("git", "submodule", "status", "--", *SUBMODULES, cwd=REPO, capture_output=True, text=True).stdout
    if any(not line.startswith(" ") for line in status.splitlines()):
        sys.exit(f"check out the pinned commits: git submodule update --init -- {' '.join(SUBMODULES)}")
    if not (TREES["tde2e"] / "CMakeLists.txt").is_file():
        sys.exit("check out submodules/telegram-ios/third-party/td/td: git -C submodules/telegram-ios submodule update --init -- third-party/td/td")


def copy(source, target):
    shutil.copytree(source, target, symlinks=True, ignore=shutil.ignore_patterns(".git"))


def prepare(sources, environment):
    for submodule in SUBMODULES:
        copy(REPO / submodule, sources / Path(submodule).name)
    copy(IOS / "third-party/rnnoise", sources / "rnnoise")
    run("git", "apply", PATCH, cwd=sources, env=environment)
    portal, experiments = (sources / "generated" / name for name in ("modules/portal", "experiments"))
    portal.mkdir(parents=True)
    shutil.copy(HERE / "pipewire_stubs.h", portal)
    (portal / "pipewire_stubs.cc").write_text(stubs("pipewire_stubs.cc", (sources / "tg_owt/src/modules/portal/pipewire.sigs").read_text()))
    (sources / "generated/x11_stubs.cc").write_text(stubs("x11_stubs.cc", (HERE / "x11.sigs").read_text()))
    experiments.mkdir()
    run(sys.executable, "-I", sources / "tg_owt/src/experiments/field_trials.py", "header", "--output", experiments / "registered_field_trials.h")


def build(name, output, known, environment):
    folder = output / "build" / name
    version, checksum = pinned(name) if name in PINS else (None, None)
    if name in DOWNLOADS:
        unpack(DOWNLOADS[name] / f"{name}-{version}.tar.gz", checksum, folder)
    else:
        copy(Path(str(TREES[name]).format(version=version)), folder)
    with open(folder.with_suffix(".log"), "wb") as log:
        for command in commands(name, known):
            try:
                run(*command, cwd=folder, env=environment, stdout=log, stderr=log)
            except subprocess.CalledProcessError:
                sys.exit(f"{name} failed, see {log.name}")
    for archive in ARCHIVES[name]:
        run("llvm-objcopy-18", "--strip-unneeded", folder / archive, output / "lib" / Path(archive).name)


def publish_headers(output, *, standalone=False):
    for name, target in HEADERS.items():
        source = output / "build" / target
        if not source.exists():
            continue
        path = output / "include" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if not standalone:
            path.symlink_to(os.path.relpath(source, path.parent))
        elif source.is_dir():
            shutil.copytree(source, path, ignore=lambda folder, names: [
                name for name in names if not name.endswith(".h") and not Path(folder, name).is_dir()
            ])
        else:
            shutil.copy2(source, path)
    if standalone:
        (output / FFMPEG_HEADER_LIST).write_text(
            "".join(f"{name}\n" for name in ffmpeg_header_paths(output / "include")), encoding="utf-8"
        )


def ffmpeg_header_paths(include: Path) -> list[str]:
    return sorted(path.relative_to(include).as_posix() for path in include.rglob("*.h") if path.is_file())


def ffmpeg_headers_present(output: Path) -> bool:
    try:
        recorded = (output / FFMPEG_HEADER_LIST).read_text(encoding="utf-8").splitlines()
    except (OSError, UnicodeError):
        return False
    return bool(recorded) and set(recorded).issubset(ffmpeg_header_paths(output / "include"))


def publish_ffmpeg_licences(output: Path, *built: str) -> None:
    directory = output / "licenses"
    for path in FFMPEG_LICENCES.values():
        source = output / "build" / path
        if not source.is_file():
            sys.exit(f"Cannot save FFmpeg licences: {source} is missing")
        target = directory / path
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
    stamp.finish(directory, *built)


def ffmpeg_licences(output: Path, codecs) -> dict[str, bytes]:
    directory = output / "licenses"
    try:
        if (output / stamp.UNFINISHED).exists():
            sys.exit(f"Cannot read FFmpeg licences: the cache at {output} is unfinished")
        built = stamp.saved(output)
        if not built:
            sys.exit(f"Cannot identify the FFmpeg cache at {output}: missing or empty {stamp.NAME}; rebuild FFmpeg")
        if directory.exists():
            if stamp.saved(directory) != built:
                sys.exit(f"FFmpeg licence stamp does not match the library cache at {output}; rebuild FFmpeg")
        else:
            directory = output / "build"
        return {codec: (directory / FFMPEG_LICENCES[codec]).read_bytes() for codec in codecs}
    except (OSError, UnicodeError, KeyError) as error:
        sys.exit(f"Cannot read the licences for the FFmpeg cache at {output}: {error}; rebuild FFmpeg")


def ffmpeg_licences_present(output: Path) -> bool:
    try:
        ffmpeg_licences(output, FFMPEG)
    except SystemExit:
        return False
    return True


def direct_output(output):
    try:
        for name in (".", "lib", "build", "build/calls", "build/calls/CMakeFiles", "build/temporary", "include", "sources",
                     stamp.NAME, stamp.UNFINISHED, "SHA256SUMS"):
            path = output / name
            try:
                info = path.lstat()
            except FileNotFoundError:
                continue
            if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
                return False
            if name in (stamp.NAME, stamp.UNFINISHED, "SHA256SUMS"):
                if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                    return False
            elif not stat.S_ISDIR(info.st_mode):
                return False
        return output.resolve() == output
    except (OSError, RuntimeError):
        return False


class CallsPreparation:

    def __init__(self, output, built, known, environment, libraries, tools, extra=()):
        self.output = output
        self.record = output / stamp.UNFINISHED
        self.built = built
        self.known = {key: value for key, value in known.items() if key != "jobs"}
        self.environment = environment
        self.libraries = tuple(sorted(libraries))
        engine = ("call_engine", "call_media", "call_parts")
        static = ("tg_owt", "rnnoise", "tgcalls")
        self.products = ({*(name + ".lib" for name in (*engine, *static, "probe")), *(name + ".dll" for name in engine)}
                         if sys.platform == "win32" else {*(f"lib{name}.a" for name in static), *(f"lib{name}.so" for name in engine)})
        self.tools = sorted(tools)
        self.extra = extra

    def fingerprint(self):
        digest = hashlib.sha256()
        def field(value):
            digest.update(os.fsencode(str(value)) + b"\0")
        def checksum(path):
            hasher = hashlib.sha256()
            with path.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    hasher.update(block)
            return hasher.digest()
        def member(path, name, parents, entry=None):
            kind = path if entry is None else entry
            field(name)
            if kind.is_symlink():
                field(path.readlink())
                path = path.resolve(strict=True)
                kind = path
                if not path.is_relative_to(self.output):
                    raise ValueError("not a prepared input")
            if kind.is_dir():
                if path in parents:
                    raise ValueError("recursive input")
                field("directory")
                with os.scandir(path) as entries:
                    children = sorted(entries, key=lambda child: child.name)
                for child in children:
                    member(Path(child.path), child.name, parents | {path}, child)
                field("end")
            elif kind.is_file():
                field("file")
                digest.update(checksum(path))
            else:
                raise ValueError("missing input")
        field((sys.platform, str(self.output), self.built))
        for settings in (self.known, self.environment):
            for key, value in sorted(settings.items()):
                field(key)
                field(value)
        tool_bytes = {}
        for name in self.tools:
            tool = shutil.which(name, path=self.environment["PATH"])
            field((name, tool))
            if tool:
                path = Path(tool)
                info = path.stat()
                identity = (info.st_dev, info.st_ino) if info.st_ino else str(path)
                if identity not in tool_bytes:
                    tool_bytes[identity] = checksum(path)
                digest.update(tool_bytes[identity])
        entries = {path.name for path in (self.output / "lib").iterdir()}
        if entries - set(self.libraries) - self.products:
            raise ValueError("unexpected installed library")
        for name in entries & self.products:
            path = self.output / "lib" / name
            if path.is_symlink() or not path.is_file():
                raise ValueError("unexpected final product")
        for name in ("CMakeCache.txt", "build.ninja", "CMakeFiles/rules.ninja"):
            path = self.output / "build/calls" / name
            member(path, name, set())
        for name in ("include", "sources"):
            folder = self.output / name
            if not folder.is_dir():
                raise ValueError("missing prepared directory")
            member(folder, name, set())
        for path in [*(self.output / "lib" / name for name in self.libraries), *self.extra]:
            member(path, path.name, set())
        return digest.hexdigest()

    def matches(self):
        if not self.built or not all(self.built) or not direct_output(self.output) or (self.output / stamp.NAME).exists():
            return False
        try:
            expected = self.record.read_text(encoding="ascii")
            return expected.startswith("calls-prepared:") and expected == "calls-prepared:" + self.fingerprint()
        except (OSError, ValueError, RuntimeError):
            return False

    def resume(self, builder, *args):
        if not self.matches() or not direct_output(self.output):
            return False
        try:
            for name in self.products:
                (self.output / "lib" / name).unlink(missing_ok=True)
            if sys.platform == "win32":
                (self.output / "build/calls/probe.exe").unlink(missing_ok=True)
            builder(*args)
        except (OSError, subprocess.CalledProcessError, SystemExit):
            if direct_output(self.output):
                self.record.write_bytes(b"")
            raise
        return True

    def remember(self):
        if not self.built or not all(self.built) or not direct_output(self.output):
            return
        try:
            value = "calls-prepared:" + self.fingerprint()
            with tempfile.TemporaryDirectory(dir=self.record.parent) as directory:
                pending = Path(directory) / self.record.name
                pending.write_text(value, encoding="ascii")
                pending.replace(self.record)
        except (OSError, ValueError, RuntimeError):
            pass


def build_calls(output, known, environment, preparation=None):
    folder = output / "build/calls"
    run("cmake", *shlex.split(known["toolchain"]), "-S", HERE, "-B", folder, f"-DCALLS_OUTPUT={output}", env=environment)
    if preparation is not None:
        preparation.remember()
    run("ninja", "-C", folder, f"-j{known['jobs']}", env=environment)
    run("ninja", "-C", folder, "check", env=environment)


def libraries_present(output):
    manifest = output / "SHA256SUMS"
    if not manifest.is_file():
        return False
    try:
        names = [line.partition("  ")[2] for line in manifest.read_text().splitlines()]
        for name in names:
            if not name or Path(name).name != name:
                return False
            info = (output / "lib" / name).stat()
            if not stat.S_ISREG(info.st_mode) or info.st_size == 0:
                return False
    except (OSError, UnicodeError):
        return False
    return bool(names)


def finish(output, arch, started, built):
    sums = "".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n" for path in sorted((output / "lib").iterdir()))
    (output / "SHA256SUMS").write_text(sums)
    stamp.finish(output, *built)
    print(f"{sums}{arch} is ready after {time.monotonic() - started:.0f} s")


def add_jobs_argument(parser: argparse.ArgumentParser) -> None:
    def positive_jobs(value: str) -> int:
        jobs = int(value)
        if jobs < 1:
            raise argparse.ArgumentTypeError("must be a positive integer")
        return jobs

    parser.add_argument("--jobs", type=positive_jobs, default=os.cpu_count() or 1)


def main():
    parser = argparse.ArgumentParser(description="Build WebRTC and tgcalls for Linux")
    parser.add_argument("output", type=Path)
    parser.add_argument("--arch", choices=MACHINES, default=next(filter(native, MACHINES), "x64"))
    add_jobs_argument(parser)
    parser.add_argument("--ffmpeg", action="store_true", help="build only FFmpeg and the codecs it uses, for packages/MediaDecodeXPC")
    options = parser.parse_args()
    if sys.platform != "linux":
        sys.exit("run this on Linux")
    names = FFMPEG if options.ffmpeg else tuple(RECIPES)
    output = options.output.resolve() / options.arch
    if not direct_output(output):
        sys.exit(f"choose a regular build folder for {output}")
    if not options.ffmpeg and " " in str(output):
        sys.exit("choose a folder without spaces, the compiler flags of the call libraries can't hold them")
    known = values(options.arch, options.jobs, output)
    environment = clean_environment(output, known)
    pkg_config = {name: environment[name] for name in PKG_CONFIG_VARIABLES if name in environment}
    built = digests(names, [HERE / "calls.py", HERE / "pkg-config"] if options.ffmpeg else own_files(WINDOWS_ONLY), options.arch, known["formats"], pkg_config)
    complete = libraries_present(output) and (not options.ffmpeg or
                                               ffmpeg_headers_present(output) and ffmpeg_licences_present(output))
    if complete and stamp.is_current(output, output / "SHA256SUMS", *built):
        return
    if "#" in str(output):
        sys.exit("choose an output folder without '#', FFmpeg's Makefiles treat it as a comment")
    if options.ffmpeg and " " in str(output):
        sys.exit("choose an output folder without spaces, the FFmpeg codec builds can't hold them")
    check(options.arch, names)
    started = time.monotonic()
    preparation = CallsPreparation(output, built, known, environment, (Path(archive).name for name in names for archive in ARCHIVES[name]), TOOLS)
    if not options.ffmpeg and preparation.resume(build_calls, output, known, environment):
        return finish(output, options.arch, started, built)
    if complete and not options.ffmpeg and stamp.only_last_changed(output, output / "build/calls", *built):
        (output / stamp.UNFINISHED).touch()
        build_calls(output, known, environment)
        return finish(output, options.arch, started, built)
    stamp.clear(output)
    stamp.begin(output)
    for name in ("build", "lib"):
        (output / name).mkdir()
    (output / "build/machine.ini").write_text(MACHINE_FILE.format(**known))
    for name in names:
        build(name, output, known, environment)
        print(f"{name} is ready after {time.monotonic() - started:.0f} s", flush=True)
    publish_headers(output, standalone=options.ffmpeg)
    if options.ffmpeg:
        publish_ffmpeg_licences(output, *built)
    if not options.ffmpeg:
        prepare(output / "sources", environment)
        build_calls(output, known, environment, preparation)
    finish(output, options.arch, started, built)


if __name__ == "__main__":
    main()
