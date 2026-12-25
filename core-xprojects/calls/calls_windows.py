import argparse
import hashlib
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from calls import DOWNLOADS, HEADERS, HERE, IOS, PATCH, PINS, REPO, SUBMODULES, TREES, copy, pinned, run, unpack

WINDOWS = HERE / "windows"
TOOLS = ("clang", "clang-cl", "cmake", "git", "lld-link", "llvm-ar", "llvm-lib", "llvm-readobj", "make", "meson", "nasm", "ninja")
CMAKE = "cmake -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang-cl -DCMAKE_CXX_COMPILER=clang-cl -DCMAKE_LINKER=lld-link -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL"
MESON = "meson setup build --buildtype=release --default-library=static -Db_vscrt=md"
RECIPES = {
    "openssl": [
        "perl Configure VC-WIN64A no-shared no-module no-tests no-apps no-docs no-autoload-config no-makedepend --prefix=C:/Windows/System32/openssl --openssldir=C:/Windows/System32/openssl",
        "nmake /nologo build_generated",
        "{headers}",
        "{objects}",
        "nmake /nologo libcrypto.lib libssl.lib",
    ],
    "opus": [
        CMAKE + " -B build -DOPUS_DRED=ON '-DCMAKE_C_FLAGS=/DNDEBUG /DUSE_WEIGHTS_FILE /clang:-ffile-prefix-map={output}=.'",
        "ninja -C build -j{jobs} opus",
    ],
    "vpx": [
        "sh {source}/configure --target=x86_64-win64-gcc --disable-examples --disable-unit-tests --disable-tools --disable-docs --enable-vp8 --enable-vp9 --size-limit=8192x8192 '--extra-cflags={c}'",
        "make -j{jobs} SHELL=sh libvpx.a",
        "nasm -f win64 -I./ -I{source}/ {source}/vpx_ports/float_control_word.asm -o float_control_word.o",
        "llvm-ar rcs libvpx.a float_control_word.o",
    ],
    "openh264": [MESON + " -Dtests=disabled", "ninja -C build -j{jobs} libopenh264.a"],
    "dav1d": [MESON + " -Denable_tools=false -Denable_tests=false", "ninja -C build -j{jobs}"],
    "jpeg": [
        CMAKE + " -B build -DENABLE_SHARED=FALSE -DWITH_CRT_DLL=TRUE -DWITH_TURBOJPEG=FALSE -DPNG_SUPPORTED=FALSE -DWITH_JPEG8=1 -DCMAKE_POLICY_VERSION_MINIMUM=3.5",
        "ninja -C build -j{jobs} jpeg-static",
    ],
    "ffmpeg": [
        "sh ./configure --cc=clang --ar=llvm-ar --nm=llvm-nm --ranlib=llvm-ranlib --pkg-config={pkgconfig} --target-os=win32 --arch=x86_64 '--extra-cflags={c}' '--extra-ldflags=-fms-runtime-lib=dll -Wl,-nodefaultlib:libcmt'"
        " --disable-all --disable-everything --disable-autodetect --disable-doc --disable-debug --enable-avcodec --enable-avformat --enable-libopus --enable-decoder=h264,libopus --enable-demuxer=mov,ogg --enable-parser=h264 --enable-bsf=h264_mp4toannexb",
        "make -j{jobs} SHELL=sh",
    ],
    "tde2e": [
        CMAKE.replace("clang-cl", "cl") + " -B build -DOPENSSL_FOUND=1 -DOPENSSL_INCLUDE_DIR={output}/build/openssl/include -DZLIB_FOUND=1 -DZLIB_INCLUDE_DIR={zlib} -DTDUTILS_MIME_TYPE=OFF",
        "ninja -C build -j{jobs} tl_generate_common",
        "ninja -C build -j{jobs} tde2e",
    ],
}
LIBRARIES = {
    "openssl": {"libssl.lib": "ssl.lib", "libcrypto.lib": "crypto.lib"},
    "opus": {"build/opus.lib": "opus.lib"},
    "vpx": {"libvpx.a": "vpx.lib"},
    "openh264": {"build/libopenh264.a": "openh264.lib"},
    "dav1d": {"build/src/libdav1d.a": "dav1d.lib"},
    "jpeg": {"build/jpeg-static.lib": "jpeg.lib"},
    "ffmpeg": {f"lib{name}/{name}.lib": f"{name}.lib" for name in ("avformat", "avcodec", "avutil")},
    "tde2e": {"build/tde2e/tde2e.lib": "tde2e.lib", "build/tdutils/tdutils.lib": "tdutils.lib"},
}
C_FLAGS = "-fms-runtime-lib=dll -DNDEBUG -D_CRT_SECURE_NO_WARNINGS"


def recipes(arch):
    if arch == "x64":
        return RECIPES
    if arch != "arm64":
        raise ValueError(f"unsupported Windows architecture {arch}")
    return RECIPES | {
        "openssl": [RECIPES["openssl"][0].replace("VC-WIN64A", "VC-WIN64-CLANGASM-ARM"), *RECIPES["openssl"][1:]],
        "opus": [
            RECIPES["opus"][0].replace("-DOPUS_DRED=ON", "-DOPUS_DRED=ON -DOPUS_MAY_HAVE_NEON=OFF -DOPUS_PRESUME_NEON=ON")
                .replace("/DUSE_WEIGHTS_FILE", "/DUSE_WEIGHTS_FILE /DOPUS_ARM_MAY_HAVE_NEON_INTR"),
            *RECIPES["opus"][1:],
        ],
        "vpx": [RECIPES["vpx"][0].replace("x86_64-win64-gcc", "arm64-win64-gcc"), RECIPES["vpx"][1]],
        "ffmpeg": [RECIPES["ffmpeg"][0].replace("--arch=x86_64", "--arch=aarch64"), *RECIPES["ffmpeg"][1:]],
    }


def visual_studio(arch="x64", msvc_version=""):
    if msvc_version and (arch != "arm64" or not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", msvc_version)):
        sys.exit("use --msvc-version with ARM64 and a numeric Visual Studio toolset version")
    finder = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio/Installer/vswhere.exe")
    found = subprocess.run([finder, "-products", "*", "-latest", "-utf8", "-property", "installationPath"], capture_output=True, encoding="utf-8").stdout.strip() if finder.is_file() else ""
    script = Path(found, "VC/Auxiliary/Build", "vcvarsall.bat" if arch == "arm64" else "vcvars64.bat")
    argument = " arm64" if arch == "arm64" else ""
    if msvc_version:
        argument += f" -vcvars_ver={msvc_version}"
    if not found or not script.is_file():
        sys.exit("install the Visual Studio Build Tools with the C++ build tools")
    try:
        lines = subprocess.run(f'cmd /d /u /c ""{script}"{argument} >nul && set"', capture_output=True, check=True).stdout.decode("utf-16-le").splitlines()
    except subprocess.CalledProcessError:
        if msvc_version:
            sys.exit(f"cannot select ARM64 MSVC {msvc_version}: install the matching Visual Studio C++ tools")
        raise
    studio = {name.upper(): value for name, separator, value in (line.partition("=") for line in lines) if separator and name}
    if msvc_version:
        chosen = studio.get("VCTOOLSVERSION", "")
        if not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", chosen) or not (chosen == msvc_version or chosen.startswith(msvc_version + ".")):
            sys.exit(f"Visual Studio selected {chosen or 'no toolset'}, not {msvc_version}")
        expected = Path(found, "VC/Tools/MSVC", chosen).resolve()
        installed = studio.get("VCTOOLSINSTALLDIR")
        compiler = shutil.which("cl", path=studio.get("PATH", ""))
        if not installed or Path(installed).resolve() != expected or not compiler or Path(compiler).resolve() != (expected / "bin/HostARM64/ARM64/cl.exe").resolve():
            sys.exit(f"Visual Studio did not select the native ARM64 compiler of {expected}")
        print(f"Visual Studio ARM64 toolset: {chosen}", flush=True)
    return studio


def git_tools(path):
    git = shutil.which("git", path=path)
    folders = [folder / "usr/bin" for folder in Path(git).resolve().parents] if git else []
    return next((folder for folder in folders if (folder / "perl.exe").is_file() and (folder / "sh.exe").is_file()), None)


def unix_path(path):
    return f"/{path.drive[0].lower()}{path.as_posix()[2:]}"


def clean_environment(output, studio):
    unix = git_tools(studio["PATH"])
    if unix is None:
        sys.exit("install Git for Windows with its Unix tools")
    kept = {name: studio[name] for name in ("APPDATA", "COMSPEC", "INCLUDE", "LIB", "LIBPATH", "LOCALAPPDATA", "PATHEXT", "PROCESSOR_ARCHITECTURE", "PROGRAMDATA", "SDKROOT", "SYSTEMDRIVE", "SYSTEMROOT", "USERPROFILE", "WINDIR") if name in studio}
    folder = (output / "build/temporary").as_posix()
    return kept | {
        "PATH": f"{studio['PATH']};{unix}", "TEMP": folder, "TMP": folder, "TMPDIR": folder, "TZ": "UTC", "LC_ALL": "C.UTF-8", "SOURCE_DATE_EPOCH": "315532800",
        "GIT_CEILING_DIRECTORIES": str(output), "PERL": "perl", "PERL5LIB": unix_path(WINDOWS / "perl"), "CONFIGURE_INSIST": "1",
        "CALLS_OPUS": (output / "build/opus").as_posix(),
    }


def compilers(name, output, arch="x64"):
    if name == "tde2e":
        return {"_CL_": f'"/d1trimfile:{output}\\\\"'}
    if name == "vpx":
        tools = {"CC": "clang", "CXX": "clang++", "LD": "clang", "AR": "llvm-ar", "NM": "llvm-nm", "AS": "nasm", "STRIP": "true"}
        if arch == "arm64":
            del tools["AS"]
        return tools
    return {} if name == "ffmpeg" else {"CC": "clang-cl", "CXX": "clang-cl"}


def check(path, arch="x64"):
    needed = [name for name in TOOLS if arch == "x64" or name != "nasm"]
    missing = [name for name in needed if shutil.which(name, path=path) is None]
    if missing:
        sys.exit(f"put {', '.join(missing)} on the PATH, see core-xprojects/calls/README.md")
    status = run("git", "submodule", "status", "--", *SUBMODULES, cwd=REPO, capture_output=True, text=True).stdout
    if any(not line.startswith(" ") for line in status.splitlines()):
        sys.exit(f"check out the pinned commits: git submodule update --init -- {' '.join(SUBMODULES)}")
    if not DOWNLOADS["opus"].is_dir() or not (TREES["tde2e"] / "tde2e").is_dir():
        sys.exit(f"check out {IOS.relative_to(REPO).as_posix()} as core-xprojects/calls/README.md says")


def x64_path(path):
    folders = []
    quoted = False
    for entry in os.environ.get("PATH", "").split(os.pathsep):
        if '"' in entry or quoted:
            if entry.count('"') % 2:
                quoted = not quoted
            continue
        folder = Path(entry)
        if folder.is_absolute():
            folders.append(folder)
    clang = Path(shutil.which("clang", path=path) or "")
    driver = Path(shutil.which("clang-cl", path=path) or "")
    paired = clang.name.lower() == "clang.exe" and driver == clang.parent / "clang-cl.exe"
    if paired and clang.parent in folders and os.path.isfile(clang.parent / "swiftc.exe"):
        folder = clang.parent
    else:
        folder = next((entry for entry in folders if os.path.isfile(entry / "swiftc.exe")), None)
    if not folder:
        sys.exit("put the Swift for Windows toolchain on PATH before building x64 calls")
    try:
        resolved = folder.resolve()
        if os.pathsep in str(resolved) or resolved.samefile(Path.cwd().resolve()) or any(REPO.samefile(p) for p in (resolved, *resolved.parents)):
            sys.exit("select a Swift toolchain outside the working directory and repository")
        if any(not (folder / name).is_file() or (folder / name).resolve() != resolved / name for name in ("swiftc.exe", "clang.exe", "clang-cl.exe")):
            sys.exit("use clang and clang-cl from the same Swift for Windows toolchain")
    except (OSError, RuntimeError) as error:
        sys.exit(f"cannot verify the Swift toolchain directory: {error}")
    def matches(search):
        return all(Path(shutil.which(name, path=search) or "") == folder / (name + ".exe") for name in ("clang", "clang-cl"))
    if matches(path):
        return path
    preferred = str(folder) + os.pathsep + path
    if not matches(preferred):
        sys.exit("cannot select Swift clang and clang-cl on PATH")
    for name in ("cl", "link", "nmake", "git", "sh", "perl", "cmake", "ninja", "nasm", "make", "meson"):
        current = shutil.which(name, path=path)
        if shutil.which(name, path=preferred) != current:
            sys.exit(f"selecting Swift clang would change {name} on PATH")
        if current and not Path(current).is_absolute():
            extensions = (os.environ.get("PATHEXT") or ".COM;.EXE;.BAT;.CMD;.VBS;.JS;.WS;.MSC").split(";")
            if any((folder / (name + ext)).is_file() for ext in ("", ".exe", *extensions)):
                sys.exit(f"cannot verify {name} on PATH from the current directory")
    return preferred


def zlib(path, arch="x64"):
    compiler = Path(shutil.which("clang", path=path)).resolve()
    root = next((folder for folder in compiler.parents if (folder / "Platforms").is_dir()), compiler.parent)
    machine = "aarch64" if arch == "arm64" else "x86_64"
    libraries = sorted(root.glob(f"Platforms/*/Windows.platform/Developer/SDKs/Windows.sdk/usr/lib/swift_static/windows/{machine}/zlibstatic.lib"))
    if not libraries or not libraries[-1].is_file():
        sys.exit(f"no zlibstatic.lib below {root}: use the clang of Swift for Windows")
    return libraries[-1]


def openssl_objects(makefile):
    rules = (re.search(rf"^{library}:((?:.*\\\n)*.*)", makefile, re.M)[1] for library in (r"libcrypto\.lib", r"libssl\.lib"))
    return list(dict.fromkeys(name for rule in rules for name in re.findall(r"[\w./\\-]+\.obj", rule)))


def openssl_headers(makefile):
    return re.findall(r"\S+\.h(?!\S)", re.search(r"^GENERATED=((?:.*\\\n)*.*)", makefile, re.M)[1])


def commands(name, folder, known):
    for line in recipes(known.get("arch", "x64"))[name]:
        if line == "{headers}":
            yield [["nmake", "/nologo", *openssl_headers((folder / "makefile").read_text(errors="replace"))]]
        elif line == "{objects}":
            objects = openssl_objects((folder / "makefile").read_text(errors="replace"))
            yield [["nmake", "/nologo", *objects[start:start + 12]] for start in range(0, len(objects), 12)]
        else:
            yield [[part.format(**known) for part in shlex.split(line)]]


def build(name, output, known, environment):
    folder = output / "build" / name
    version, checksum = pinned(name) if name in PINS else (None, None)
    if name in DOWNLOADS:
        unpack(DOWNLOADS[name] / f"{name}-{version}.tar.gz", checksum, folder)
    else:
        copy(Path(str(TREES[name]).format(version=version)), folder)
    source = folder
    if name == "vpx":
        source = folder.rename(folder.with_name("vpx-source"))
        folder.mkdir()
        shutil.copytree(source / "vpx", folder / "vpx")
    if name == "openh264":
        (folder / "test").mkdir(exist_ok=True)
        (folder / "test/meson.build").touch()
    environment = environment | compilers(name, output, known.get("arch", "x64"))
    log = folder.with_suffix(".log")

    def start(command):
        program = shutil.which(command[0], path=environment["PATH"]) or command[0]
        return subprocess.run([program, *command[1:]], cwd=folder, env=environment, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    with open(log, "wb") as text, ThreadPoolExecutor(known["jobs"]) as pool:
        for group in commands(name, folder, known | {"source": source.as_posix()}):
            for result in pool.map(start, group):
                text.write(result.stdout)
                if result.returncode:
                    text.close()
                    sys.exit(f"{name} failed, see {log}")
    for library, target in LIBRARIES[name].items():
        shutil.copy(folder / library, output / "lib" / target)


def prepare(sources, environment):
    for submodule in SUBMODULES:
        copy(REPO / submodule, sources / Path(submodule).name)
    copy(IOS / "third-party/rnnoise", sources / "rnnoise")
    run("git", "apply", "--ignore-whitespace", PATCH, cwd=sources, env=environment)
    experiments = sources / "generated/experiments"
    experiments.mkdir(parents=True)
    run(sys.executable, "-I", sources / "tg_owt/src/experiments/field_trials.py", "header", "--output", experiments / "registered_field_trials.h")


def copy_headers(output):
    for name, target in HEADERS.items():
        source, path = output / "build" / target, output / "include" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if source.is_dir():
            shutil.copytree(source, path, ignore=lambda folder, names: [name for name in names if not name.endswith(".h") and not Path(folder, name).is_dir()])
        else:
            shutil.copy(source, path)
    shutil.copy(WINDOWS / "zlib.h", output / "include")


def exports(description):
    return re.findall(r"^\s*Name: (\S+)$", description, re.M)


def check_library(output, library, environment):
    path = output / f"lib/{library}.dll"
    names = exports(run("llvm-readobj", "--coff-exports", path, env=environment, capture_output=True, text=True).stdout)
    foreign = [name for name in names if not name.startswith(f"{library}_")]
    if not names or foreign:
        sys.exit(f"{path.name} exports {', '.join(foreign) or 'nothing'}")
    if output.as_posix().lower().encode() in path.read_bytes().lower().replace(b"\\", b"/"):
        sys.exit(f"{path.name} has paths of this machine in it")


def check_arm64_image(path):
    with path.open("rb") as file:
        dos = file.read(64)
        if len(dos) == 64 and dos[:2] == b"MZ":
            file.seek(int.from_bytes(dos[60:64], "little"))
            if file.read(6) == b"PE\0\0\x64\xaa":
                print(f"{path.name}: ARM64 (0xAA64)", flush=True)
                return
    sys.exit(f"{path} is not a native ARM64 PE image")


def check_arm64_compilers(environment):
    compilers = [shutil.which(name, path=environment["PATH"]) for name in ("clang", "clang-cl")]
    if None in compilers or Path(compilers[0]).resolve().parent != Path(compilers[1]).resolve().parent:
        sys.exit("use clang and clang-cl from the same ARM64 Swift toolchain")
    target = run("clang", "-dumpmachine", env=environment, capture_output=True, text=True).stdout.strip()
    version = run("clang-cl", "--version", env=environment, capture_output=True, text=True).stdout
    clang_cl = re.search(r"^Target: (\S+)$", version, re.M)
    def native_target(value):
        return re.fullmatch(r"(?:aarch64|arm64)-[^-]+-windows-msvc\S*", value, re.I) is not None
    if not native_target(target) or clang_cl is None or not native_target(clang_cl[1]):
        sys.exit(f"use native ARM64 Swift clang and clang-cl (found {target}, {clang_cl[1] if clang_cl else 'unknown'})")
    print(f"clang: {target}; clang-cl: {clang_cl[1]}", flush=True)


def build_calls(output, known, environment):
    folder = output / "build/calls"
    configure = [part.format(**known) for part in shlex.split(CMAKE)]
    if known.get("arch") == "arm64":
        configure.append("-DCALLS_ARCH=arm64")
    run(*configure, "-S", HERE, "-B", folder, f"-DCALLS_OUTPUT={output.as_posix()}", env=environment)
    run("ninja", "-C", folder, f"-j{known['jobs']}", env=environment)
    for library in ("call_engine", "call_parts"):
        check_library(output, library, environment)
        if known.get("arch") == "arm64":
            check_arm64_image(output / f"lib/{library}.dll")
    if known.get("arch") == "arm64":
        for name in ("probe.exe", "engine_probe.exe", "group_probe.exe"):
            check_arm64_image(folder / name)
    run("ninja", "-C", folder, "check", env=environment | {"PATH": f"{output / 'lib'};{environment['PATH']}"})


def pkg_config(output):
    script = output / "build/pkg-config"
    script.write_bytes((WINDOWS / "pkg-config").read_bytes().replace(b"\r\n", b"\n"))
    return script.as_posix()


def main():
    parser = argparse.ArgumentParser(description="Build WebRTC, tgcalls and call_engine.dll on Windows x64 or ARM64")
    parser.add_argument("output", type=Path)
    parser.add_argument("--arch", choices=("x64", "arm64"), default="x64")
    parser.add_argument("--msvc-version", default="", help="ARM64 only: select an installed Visual Studio toolset version")
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    options = parser.parse_args()
    if options.msvc_version and options.arch != "arm64":
        parser.error("--msvc-version requires --arch arm64")
    if sys.platform != "win32":
        sys.exit("run this on Windows, or calls.py on Linux")
    arch = options.arch
    if arch == "arm64":
        if platform.machine().lower() not in ("arm64", "aarch64"):
            sys.exit("ARM64 requires Windows on ARM64 to run the native probes")
        check_arm64_image(Path(sys.executable))
    output = options.output.resolve() / arch
    if output.exists():
        sys.exit(f"{output} is there already: remove it or choose another folder")
    environment = clean_environment(output, visual_studio(arch, options.msvc_version) if options.msvc_version else visual_studio(arch))
    if arch == "x64":
        environment["PATH"] = x64_path(environment["PATH"])
        zlib_library = zlib(environment["PATH"], arch)
    os.environ["PATH"] = environment["PATH"]
    check(environment["PATH"], arch)
    if arch == "arm64":
        check_arm64_compilers(environment)
        zlib_library = zlib(environment["PATH"], arch)
    for name in ("build/temporary", "lib"):
        (output / name).mkdir(parents=True)
    known = {"arch": arch, "jobs": options.jobs, "output": output.as_posix(), "c": C_FLAGS, "pkgconfig": pkg_config(output), "zlib": WINDOWS.as_posix()}
    started = time.monotonic()
    for name in RECIPES:
        build(name, output, known, environment)
        print(f"{name} is ready after {time.monotonic() - started:.0f} s", flush=True)
    shutil.copy(zlib_library, output / "lib")
    prepare(output / "sources", environment)
    copy_headers(output)
    build_calls(output, known, environment)
    sums = "".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n" for path in sorted((output / "lib").iterdir()))
    (output / "SHA256SUMS").write_text(sums)
    print(f"{sums}{arch} is ready after {time.monotonic() - started:.0f} s")


if __name__ == "__main__":
    main()
