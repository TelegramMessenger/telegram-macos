import argparse
import hashlib
import os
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


def visual_studio():
    finder = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio/Installer/vswhere.exe")
    found = subprocess.run([finder, "-products", "*", "-latest", "-utf8", "-property", "installationPath"], capture_output=True, encoding="utf-8").stdout.strip() if finder.is_file() else ""
    script = Path(found, "VC/Auxiliary/Build/vcvars64.bat")
    if not found or not script.is_file():
        sys.exit("install the Visual Studio Build Tools with the C++ build tools")
    lines = subprocess.run(f'cmd /d /u /c ""{script}" >nul && set"', capture_output=True, check=True).stdout.decode("utf-16-le").splitlines()
    return {name.upper(): value for name, separator, value in (line.partition("=") for line in lines) if separator and name}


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


def compilers(name, output):
    if name == "tde2e":
        return {"_CL_": f'"/d1trimfile:{output}\\\\"'}
    if name == "vpx":
        return {"CC": "clang", "CXX": "clang++", "LD": "clang", "AR": "llvm-ar", "NM": "llvm-nm", "AS": "nasm", "STRIP": "true"}
    return {} if name == "ffmpeg" else {"CC": "clang-cl", "CXX": "clang-cl"}


def check(path):
    missing = [name for name in TOOLS if shutil.which(name, path=path) is None]
    if missing:
        sys.exit(f"put {', '.join(missing)} on the PATH, see core-xprojects/calls/README.md")
    status = run("git", "submodule", "status", "--", *SUBMODULES, cwd=REPO, capture_output=True, text=True).stdout
    if any(not line.startswith(" ") for line in status.splitlines()):
        sys.exit(f"check out the pinned commits: git submodule update --init -- {' '.join(SUBMODULES)}")
    if not DOWNLOADS["opus"].is_dir() or not (TREES["tde2e"] / "tde2e").is_dir():
        sys.exit(f"check out {IOS.relative_to(REPO).as_posix()} as core-xprojects/calls/README.md says")


def zlib(path):
    compiler = Path(shutil.which("clang", path=path)).resolve()
    root = next((folder for folder in compiler.parents if (folder / "Platforms").is_dir()), compiler.parent)
    libraries = sorted(root.glob("Platforms/*/Windows.platform/Developer/SDKs/Windows.sdk/usr/lib/swift_static/windows/x86_64/zlibstatic.lib"))
    if not libraries:
        sys.exit(f"no zlibstatic.lib below {root}: use the clang of Swift for Windows")
    return libraries[-1]


def openssl_objects(makefile):
    rules = (re.search(rf"^{library}:((?:.*\\\n)*.*)", makefile, re.M)[1] for library in (r"libcrypto\.lib", r"libssl\.lib"))
    return list(dict.fromkeys(name for rule in rules for name in re.findall(r"[\w./\\-]+\.obj", rule)))


def openssl_headers(makefile):
    return re.findall(r"\S+\.h(?!\S)", re.search(r"^GENERATED=((?:.*\\\n)*.*)", makefile, re.M)[1])


def commands(name, folder, known):
    for line in RECIPES[name]:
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
    environment = environment | compilers(name, output)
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


def build_calls(output, known, environment):
    folder = output / "build/calls"
    configure = [part.format(**known) for part in shlex.split(CMAKE)]
    run(*configure, "-S", HERE, "-B", folder, f"-DCALLS_OUTPUT={output.as_posix()}", env=environment)
    run("ninja", "-C", folder, f"-j{known['jobs']}", env=environment)
    for library in ("call_engine", "call_parts"):
        check_library(output, library, environment)
    run("ninja", "-C", folder, "check", env=environment | {"PATH": f"{output / 'lib'};{environment['PATH']}"})


def pkg_config(output):
    script = output / "build/pkg-config"
    script.write_bytes((WINDOWS / "pkg-config").read_bytes().replace(b"\r\n", b"\n"))
    return script.as_posix()


def main():
    parser = argparse.ArgumentParser(description="Build WebRTC, tgcalls and call_engine.dll on Windows x64")
    parser.add_argument("output", type=Path)
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    options = parser.parse_args()
    if sys.platform != "win32":
        sys.exit("run this on Windows, or calls.py on Linux")
    output = options.output.resolve() / "x64"
    if output.exists():
        sys.exit(f"{output} is there already: remove it or choose another folder")
    environment = clean_environment(output, visual_studio())
    os.environ["PATH"] = environment["PATH"]
    check(environment["PATH"])
    for name in ("build/temporary", "lib"):
        (output / name).mkdir(parents=True)
    known = {"jobs": options.jobs, "output": output.as_posix(), "c": C_FLAGS, "pkgconfig": pkg_config(output), "zlib": WINDOWS.as_posix()}
    started = time.monotonic()
    for name in RECIPES:
        build(name, output, known, environment)
        print(f"{name} is ready after {time.monotonic() - started:.0f} s", flush=True)
    shutil.copy(zlib(environment["PATH"]), output / "lib")
    prepare(output / "sources", environment)
    copy_headers(output)
    build_calls(output, known, environment)
    sums = "".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n" for path in sorted((output / "lib").iterdir()))
    (output / "SHA256SUMS").write_text(sums)
    print(f"{sums}x64 is ready after {time.monotonic() - started:.0f} s")


if __name__ == "__main__":
    main()
