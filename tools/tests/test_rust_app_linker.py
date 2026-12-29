import json
import os
import platform
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "rust/app/build.sh"
VSWHERE = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")) / "Microsoft Visual Studio/Installer/vswhere.exe"

CARGO_TOML = """[package]
name = "telegram-rust"
version = "0.1.0"
edition = "2021"

[lib]
crate-type = ["staticlib"]
"""

LIB_RS = """#[no_mangle]
pub extern "C" fn loom_bridge_probe() -> i32 {
    42
}
"""

BUILD_RS = """fn main() {
    println!("cargo:rerun-if-changed=build.rs");
}
"""

STUB_CARGO = """#!/bin/bash
set -euo pipefail
if [ "$1" = -vV ]; then
    printf 'host: %s\\n' "${TELEGRAM_FIXTURE_HOST:-x86_64-pc-windows-msvc}${TELEGRAM_FIXTURE_CR:-}"
    exit 0
fi
out="${TELEGRAM_FIXTURE_OUT:?}"
printf '%s\\n' "$PATH" > "$out/path"
printf '%s\\n' "$@" > "$out/args"
env | grep -E '^CARGO_TARGET_[A-Za-z0-9_]*_LINKER=' > "$out/linker" || true
kind=staticlib
target="${TELEGRAM_FIXTURE_TARGET:-}"
target_dir="${CARGO_TARGET_DIR:-$out/target}"
prev=""
for arg in "$@"; do
    case "$prev" in
        --target-dir) target_dir="$arg" ;;
        --target) target="$arg" ;;
        --crate-type) kind="$arg" ;;
    esac
    prev="$arg"
done
if [ -n "${TELEGRAM_FIXTURE_HOST:-}" ] && [ -n "$target" ]; then
    [ "$target" = "$TELEGRAM_FIXTURE_HOST" ] || exit 1
fi
folder="$target_dir/$target/release"
mkdir -p "$folder"
name=telegram_rust.lib
if [ "$kind" = cdylib ]; then name=libtelegram_rust.dylib; fi
for file in ${TELEGRAM_FIXTURE_FILES:-$name}; do
    printf '%s' "$file" > "$folder/$file"
done
"""

STUB_RUSTC = """#!/bin/bash
if [ "${1:-}" = "--print" ]; then
    folder="${TELEGRAM_FIXTURE_OUT:?}/rust-libdir-${4:?}"
    mkdir -p "$folder"
    printf '%s\\n' "$folder"
fi
"""

STUB_UNAME_ENV = """uname() {
    case "${1:--s}" in
        -s) printf '%s\\n' "${TELEGRAM_FIXTURE_UNAME:-MINGW64_NT-10.0}" ;;
        -m) printf '%s\\n' "${TELEGRAM_FIXTURE_MACHINE:-x86_64}" ;;
        *) printf '%s\\n' x86_64 ;;
    esac
}
"""


def bash_program():
    program = shutil.which("git")
    if program:
        for folder in Path(program).resolve().parents:
            candidate = folder / "bin/bash.exe"
            if candidate.is_file():
                return candidate
    program = shutil.which("bash")
    if program and platform.system() == "Windows":
        return None
    return Path(program) if program else None


def visual_studio_environment():
    if not VSWHERE.is_file():
        return None
    done = subprocess.run([str(VSWHERE), "-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64", "-property", "installationPath"], capture_output=True, text=True)
    installation = done.stdout.strip()
    developer_shell = Path(installation) / "Common7/Tools/VsDevCmd.bat" if installation else None
    if not developer_shell or not developer_shell.is_file():
        return None
    done = subprocess.run(["cmd", "/d", "/s", "/c", "call", str(developer_shell), "-arch=x64", "-no_logo", "&&", "set"], capture_output=True, text=True, errors="replace")
    if done.returncode:
        return None
    environment = {}
    for line in done.stdout.splitlines():
        name, equals, value = line.partition("=")
        if equals and name:
            environment["PATH" if name.casefold() == "path" else name] = value
    if "INCLUDE" not in environment or "LIB" not in environment:
        return None
    return environment


def stage_script(root, source):
    for path in (source, ROOT / "core-xprojects/windows-msvc-path.sh"):
        target = root / path.relative_to(ROOT)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, target)
    return root / source.relative_to(ROOT)


class NativeArtifacts(unittest.TestCase):
    def check_outputs(self, system, host, project, target, files, case):
        bash = bash_program()
        if not bash:
            self.skipTest("needs bash")
        with tempfile.TemporaryDirectory(prefix="Cargo outputs ") as tmp:
            root = Path(tmp).resolve()
            script = root / project / "build.sh"
            for folder in (script.parent, root / "packages/Loom/Devkit/media", root / "submodules/tlottie", root / "packages/TelegramHost"):
                folder.mkdir(parents=True, exist_ok=True)
                (folder / "Cargo.toml").touch()
            stage_script(root, ROOT / project / "build.sh")
            for name, text in (("cargo", STUB_CARGO), ("rustup", "#!/bin/sh\nexit 0\n")):
                stub = root / name
                stub.write_bytes(text.encode("utf-8"))
                stub.chmod(0o755)
            env = root / "env.sh"
            env.write_bytes((STUB_UNAME_ENV + """
sed() { if [ "$1" = -b ]; then shift; fi; command sed "$@"; }
""").encode("utf-8"))
            if case == "stale":
                flat = root / target / "release"
                flat.mkdir(parents=True)
                for name in files:
                    (flat / name).write_bytes(b"stale")
            settings = dict(PATH=os.pathsep.join([str(root), *bash_system_folders()]), HOME=root.as_posix(),
                            BASH_ENV=env.as_posix(), TELEGRAM_FIXTURE_OUT=root.as_posix(), TELEGRAM_FIXTURE_UNAME=system,
                            TELEGRAM_FIXTURE_HOST=host, TELEGRAM_FIXTURE_TARGET="" if case == "default" else host,
                            TELEGRAM_FIXTURE_FILES=" ".join(files), TELEGRAM_FIXTURE_CR="\r" if "windows" in host else "")
            if "SystemRoot" in os.environ:
                settings["SystemRoot"] = os.environ["SystemRoot"]
            done = subprocess.run([bash, script], cwd=root / "packages/TelegramHost", env=settings, capture_output=True, timeout=30)
            self.assertEqual(done.returncode, 0, done.stderr)
            for source, name in files.items():
                self.assertEqual((script.parent / "build" / name).read_bytes(), source.encode())

    def test_windows_helpers_use_current_dlls_and_import_libraries(self):
        for host in ("x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc"):
            for project, target, files in (
                ("rust/app", "rust/target", {"telegram_rust.lib": "loom_bridge.lib"}),
                ("core-xprojects/tlottie", "core-xprojects/tlottie/build/lib", {"tlottie.dll": "tlottie.dll", "tlottie.dll.lib": "tlottie.lib"}),
                ("core-xprojects/loom-media", "core-xprojects/loom-media/build/cargo", {"loom_media.dll": "loom_media.dll", "loom_media.dll.lib": "loom_media.lib"}),
            ):
                for case in ("default", "clean", "stale"):
                    with self.subTest(host=host, project=project, case=case):
                        self.check_outputs("MINGW64_NT-10.0", host, project, target, files, case)

    def test_static_media_libraries_use_the_native_target(self):
        for system, host, name, target in (("Linux", "x86_64-unknown-linux-gnu", "tlottie", "lib"),
                                            ("Linux", "x86_64-unknown-linux-gnu", "loom-media", "cargo"),
                                            ("Darwin", "aarch64-apple-darwin", "loom-media", "cargo")):
            with self.subTest(system=system, name=name):
                library = "lib" + name.replace("-", "_") + ".a"
                self.check_outputs(system, host, "core-xprojects/" + name, f"core-xprojects/{name}/build/{target}", {library: library}, "stale")


@unittest.skipUnless(platform.system() == "Windows", "Git for Windows linker path is Windows-specific")
class Linker(unittest.TestCase):
    def setUp(self):
        self.bash = bash_program()
        if not self.bash:
            self.skipTest("no suitable bash: install Git for Windows and put its cmd folder on PATH")

    def sandbox(self, folders, environment=None, script=SCRIPT):
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root, True)
        app = root / "rust/app"
        (app / "src").mkdir(parents=True)
        stage_script(root, script)
        (app / "Cargo.toml").write_text(CARGO_TOML, encoding="utf-8", newline="\n")
        (app / "src/lib.rs").write_text(LIB_RS, encoding="utf-8", newline="\n")
        (app / "build.rs").write_text(BUILD_RS, encoding="utf-8", newline="\n")
        record = root / "record"
        record.mkdir()
        stub = root / "stub-tools"
        stub.mkdir()
        for name, text in (("cargo", STUB_CARGO), ("rustc", STUB_RUSTC)):
            (stub / name).write_text(text, encoding="utf-8", newline="\n")
        (root / "env.sh").write_text(STUB_UNAME_ENV, encoding="utf-8", newline="\n")
        (root / "fake-usr-bin" / "link.exe").parent.mkdir()
        (root / "fake-usr-bin/link.exe").write_bytes(b"")
        for name in ("fake-msvc-bin", "fake-msvc-arm64", "fake-linker-only"):
            (root / name).mkdir()
            (root / name / "link.exe").write_bytes(b"")
        for name in ("fake-msvc-bin", "fake-msvc-arm64"):
            (root / name / "cl.exe").write_bytes(b"")
        path = [stub, *(root / folder for folder in folders), *(Path(folder) for folder in bash_system_folders())]
        settings = {name: value for name, value in os.environ.items() if not name.startswith("CARGO_")} | {
            "PATH": os.pathsep.join(str(folder) for folder in path),
            "BASH_ENV": str(root / "env.sh").replace("\\", "/"),
            "TELEGRAM_FIXTURE_OUT": str(record).replace("\\", "/"),
            "TELEGRAM_FIXTURE_UNAME": "MINGW64_NT-10.0",
            "TELEGRAM_FIXTURE_MACHINE": "x86_64",
        }
        settings.update(environment or {})
        return root, record, settings, app / "build.sh"

    def run_script(self, settings, root, script):
        return subprocess.run([str(self.bash), str(script)], cwd=str(root), env=settings, capture_output=True, text=True, errors="replace", timeout=120)

    def recorded_path(self, record):
        return (record / "path").read_text(encoding="utf-8", errors="replace").strip()

    def check_stub_build(self, folders, environment=None, ok=True):
        root, record, settings, script = self.sandbox(folders, environment)
        done = self.run_script(settings, root, script)
        message = f"{done.stderr!r} {done.stdout!r} {[str(path.relative_to(root)) for path in root.rglob('*')]}"
        self.assertEqual(done.returncode, 0 if ok else 1, message)
        self.assertEqual((root / "rust/app/build/loom_bridge.lib").is_file(), ok, message)
        path = self.recorded_path(record) if (record / "path").is_file() else None
        return done, path, record

    def msvc_at_front(self, path, name):
        return path.split(":")[0].endswith("/" + name)

    def test_coreutils_link_first_gets_the_msvc_directory_front(self):
        for order in (["fake-usr-bin", "fake-msvc-bin"], ["fake-msvc-bin", "fake-usr-bin"]):
            with self.subTest(order=order):
                done, path, _ = self.check_stub_build(order)
                self.assertTrue(self.msvc_at_front(path, "fake-msvc-bin"), path)
                self.assertLess(path.index("/fake-msvc-bin"), path.index(next(entry for entry in path.split(":") if entry.endswith("/usr/bin"))), path)

    def test_without_the_msvc_linker_cargo_decides_how_to_link(self):
        _, path, _ = self.check_stub_build(["fake-usr-bin"])
        self.assertNotIn("/fake-msvc-bin", path)

    def test_a_linker_without_a_compiler_is_not_taken_for_msvc(self):
        _, path, _ = self.check_stub_build(["fake-usr-bin", "fake-linker-only"])
        self.assertFalse(self.msvc_at_front(path, "fake-linker-only"), path)

    def test_an_explicit_linker_of_the_environment_is_kept(self):
        for variable in ("CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER", "CARGO_TARGET_AARCH64_PC_WINDOWS_MSVC_LINKER"):
            with self.subTest(variable=variable):
                linker = "C:/tools/my-link.exe"
                done, path, record = self.check_stub_build(["fake-usr-bin", "fake-msvc-bin"], {variable: linker})
                self.assertEqual((record / "linker").read_text(encoding="utf-8"), f"{variable}={linker}\n")
                self.assertTrue(self.msvc_at_front(path, "fake-msvc-bin"), path)

    def test_arm64_tools_of_this_system_are_taken_the_same_way(self):
        done, path, _ = self.check_stub_build(["fake-usr-bin", "fake-msvc-arm64"])
        self.assertTrue(self.msvc_at_front(path, "fake-msvc-arm64"), path)

    def test_other_systems_do_not_reorder_the_path(self):
        root, record, settings, script = self.sandbox(["fake-usr-bin", "fake-msvc-bin"], {"TELEGRAM_FIXTURE_UNAME": "Darwin", "TELEGRAM_FIXTURE_MACHINE": "x86_64"})
        done = self.run_script(settings, root, script)
        self.assertEqual(done.returncode, 0, f"{done.stderr!r} {done.stdout!r} {[str(path.relative_to(root)) for path in root.rglob('*')]}")
        self.assertTrue((root / "rust/app/build/libloom_bridge.dylib").is_file())
        path = self.recorded_path(record)
        self.assertFalse(self.msvc_at_front(path, "fake-msvc-bin"), path)



@unittest.skipUnless(platform.system() == "Windows" and platform.machine().lower() in ("amd64", "x86_64"), "requires native Windows x64 MSVC and Rust")
class RealBuild(unittest.TestCase):
    def setUp(self):
        self.bash = bash_program()
        if not self.bash:
            self.skipTest("no suitable bash: install Git for Windows and put its cmd folder on PATH")
        self.cargo = shutil.which("cargo")
        if not self.cargo:
            self.skipTest("cargo is not on PATH")
        self.user_bin = self.git_user_bin()
        self.environment = self.developer_environment()
        if not self.user_bin or not self.environment:
            self.skipTest("the MSVC developer environment or Git for Windows is missing: a coordinator with the native tools runs this test")

    def git_user_bin(self):
        program = shutil.which("git")
        for folder in Path(program).resolve().parents if program else ():
            candidate = folder / "usr/bin"
            if (candidate / "link.exe").is_file():
                return candidate
        return None

    def developer_environment(self):
        environment = visual_studio_environment()
        if not environment:
            return None
        path = [str(self.user_bin), *(folder for folder in environment["PATH"].split(os.pathsep) if folder), str(Path(self.cargo).parent)]
        return {name: value for name, value in (os.environ | environment).items() if not name.startswith("CARGO_")} | {"PATH": os.pathsep.join(path), "CARGO_BUILD_JOBS": "2"}

    def fixture(self, script=SCRIPT, crate="rust/app", manifest=CARGO_TOML):
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root, True)
        app = root / crate
        (app / "src").mkdir(parents=True)
        program = stage_script(root, script)
        (app / "Cargo.toml").write_text(manifest, encoding="utf-8", newline="\n")
        (app / "src/lib.rs").write_text(LIB_RS, encoding="utf-8", newline="\n")
        (app / "build.rs").write_text(BUILD_RS, encoding="utf-8", newline="\n")
        done = subprocess.run([self.cargo, "generate-lockfile", "--offline"], cwd=str(app), capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        return root, program

    def test_the_fixed_script_builds_the_staticlib(self):
        root, program = self.fixture()
        done = subprocess.run([str(self.bash), str(program)], cwd=str(root), env=self.environment, capture_output=True, text=True, errors="replace", timeout=300)
        self.assertEqual(done.returncode, 0, done.stderr or done.stdout)
        self.assertTrue((root / "rust/app/build/loom_bridge.lib").is_file())

    def test_media_scripts_build_loadable_dlls_and_stage_their_import_libraries(self):
        toolchain = Path(subprocess.check_output(["rustc", "--print", "sysroot"], text=True).strip()) / "bin"
        for project, crate, name, folder in (("loom-media", "packages/Loom/Devkit/media", "loom_media", ""),
                                             ("tlottie", "submodules/tlottie", "tlottie", ""),
                                             ("tinyasr", "submodules/tinyasr", "tinyasr", "windows")):
            with self.subTest(project=project):
                manifest = CARGO_TOML.replace("telegram-rust", name).replace("staticlib", "cdylib") + "\n[features]\nc-api = []\n"
                root, script = self.fixture(ROOT / "core-xprojects" / project / "build.sh", crate, manifest)
                if project == "tinyasr":
                    pin = root / "submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml"
                    pin.parent.mkdir(parents=True)
                    pin.write_bytes(b'channel = "stable"\n')
                (root / "rustup").write_bytes(b"#!/bin/sh\nexit 0\n")
                env = dict(self.environment, PATH=str(root) + os.pathsep + self.environment["PATH"], CARGO_NET_OFFLINE="true",
                           CARGO=(toolchain / "cargo.exe").as_posix(), RUSTC=str(toolchain / "rustc.exe"))
                run = subprocess.run([self.bash, script], cwd=root, env=env, capture_output=True, timeout=120)
                self.assertEqual(run.returncode, 0, run.stderr)
                output = script.parent / "build" / folder
                self.assertGreater((output / (name + ".lib")).stat().st_size, 0)
                probe = "import ctypes, sys; print(ctypes.CDLL(sys.argv[1]).loom_bridge_probe())"
                self.assertEqual(subprocess.check_output([sys.executable, "-c", probe, output / (name + ".dll")]).strip(), b"42")

    def msvc_linker(self):
        for folder in self.environment["PATH"].split(os.pathsep):
            if (Path(folder) / "cl.exe").is_file() and (Path(folder) / "link.exe").is_file():
                return Path(folder) / "link.exe"
        self.skipTest("no directory on the developer PATH has both cl.exe and link.exe")

    def test_an_explicit_linker_still_builds(self):
        linker = self.msvc_linker()
        environment = self.environment | {"CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER": str(linker)}
        root, program = self.fixture()
        done = subprocess.run([str(self.bash), str(program)], cwd=str(root), env=environment, capture_output=True, text=True, errors="replace", timeout=300)
        self.assertEqual(done.returncode, 0, done.stderr or done.stdout)
        self.assertTrue((root / "rust/app/build/loom_bridge.lib").is_file())

    def test_cargo_config_linker_works_without_msvc_on_path(self):
        linker = self.msvc_linker()
        path = [folder for folder in self.environment["PATH"].split(os.pathsep)
                if not ((Path(folder) / "cl.exe").is_file() and (Path(folder) / "link.exe").is_file())]
        environment = self.environment | {"PATH": os.pathsep.join(path)}
        root, program = self.fixture()
        config = program.parent / ".cargo/config.toml"
        config.parent.mkdir()
        config.write_text(f"[target.x86_64-pc-windows-msvc]\nlinker = {json.dumps(str(linker))}\n", encoding="utf-8")
        done = subprocess.run([str(self.bash), str(program)], cwd=str(root), env=environment, capture_output=True, text=True, errors="replace", timeout=300)
        self.assertEqual(done.returncode, 0, done.stderr or done.stdout)
        self.assertTrue((root / "rust/app/build/loom_bridge.lib").is_file())


def bash_system_folders():
    if platform.system() == "Windows":
        program = bash_program()
        return [str(folder / "usr/bin") for folder in Path(program).resolve().parents if (folder / "usr/bin").is_dir()] if program else []
    return ["/usr/bin", "/bin"]


if __name__ == "__main__":
    unittest.main()
