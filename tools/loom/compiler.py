import hashlib
import json
import os
from pathlib import Path
import signal
import stat
import subprocess
import sys
import tempfile


def export(swift, destination, modules, **skin):
    env = dict(os.environ, **skin)
    env.pop("LOOM_DEVELOPER_CLI", None)
    subprocess.run([swift, "export-profile", destination, "--host-prelude"], env=env,
                   stdout=subprocess.DEVNULL, check=True)
    add_modules(destination, modules)


def add_modules(destination, modules):
    manifest = destination / "profile.json"
    data = json.loads(manifest.read_bytes())
    folder = destination / "modules"
    folder.mkdir()
    data["modules"] = {}
    for path in sorted(modules.glob("*.loom")):
        if not path.name.endswith(".test.loom"):
            (folder / path.name).write_bytes(path.read_bytes())
            data["modules"]["telegram:" + path.stem] = "modules/" + path.name
    manifest.write_text(json.dumps(data), encoding="utf-8")


def requested_skins(args, skins):
    if args[0] != "previews" and "loom_previews" not in args:
        return []
    files = [Path(word) for word in args[1:] if not word.lstrip().startswith(("[", "{"))]
    text = " ".join([*args, *(file.read_text(encoding="utf-8", errors="ignore") for file in files if file.is_file())])
    folders = [manifest.parent for manifest in sorted(skins.glob("*/manifest.json"))]
    return [folder for folder in folders if f'"{folder.name}"' in text or '"all"' in text]


def add_skins(swift, destination, modules, skins):
    manifest = destination / "profile.json"
    data = json.loads(manifest.read_bytes())
    data["skins"] = {}
    for source in skins:
        data["skins"][source.name] = "skins/" + source.name
        try:
            export(swift, destination / "skins" / source.name, modules, LOOM_SKIN_SOURCE=str(source))
        except subprocess.CalledProcessError:
            continue
    manifest.write_text(json.dumps(data), encoding="utf-8")


def build_compiler(manifest, target, *options):
    try:
        messages = subprocess.check_output(["cargo", "build", "--manifest-path", manifest, "--target-dir", target,
                                            "--locked", "--offline", "--release", "--quiet", "-j", "4",
                                            "--message-format=json-render-diagnostics", *options],
                                           cwd=manifest.parent if options else None)
    except subprocess.CalledProcessError:
        if options:
            sys.exit("Could not build loom-tools. For missing dependencies or a missing Rust run "
                     "cargo fetch --locked in packages/Loom/Devkit/gpui")
        raise
    programs = set()
    for line in messages.splitlines():
        if not line.startswith(b"{"):
            continue
        message = json.loads(line)
        if message.get("reason") != "compiler-artifact" or not message.get("executable"):
            continue
        if Path(message["manifest_path"]).resolve() == manifest.resolve():
            programs.add(Path(message["executable"]).resolve())
    if len(programs) != 1:
        sys.exit(f"Cargo did not report exactly one executable for {manifest}")
    return programs.pop()


def runnable(program):
    try:
        info = program.stat()
    except OSError:
        return False
    return stat.S_ISREG(info.st_mode) and info.st_size > 0 and (os.name == "nt" or os.access(program, os.X_OK))


def arguments(args, root, modules):
    command = list(args)
    measured = command[0] in {"record", "task"} and sys.platform == "darwin"
    if command[0] in {"diff", "new", "help", "--help", "-h", "record", "task"} and not measured:
        return command, False
    if command[0] == "docs":
        command = ["--host-prelude" if word == "--prelude-telegram" else word for word in command]
    if measured or command[0] in {"ast", "bench", "budget", "check", "contract-test", "docs", "find", "fuzz", "fuzz-input", "fuzz-run",
                      "graph", "lsp", "previews", "profile", "query", "run", "shot", "test", "tool", "tools", "tree", "validate"}:
        if "--repo" not in command:
            command.extend(["--repo", root])
        if command[0] == "tool" and sys.platform == "darwin" and "--overrides" not in command:
            command.extend(["--overrides", Path.home() / "Library/Application Support/Telegram Loom Screens"])
        return command, "--profile" not in command
    if "--modules" not in command:
        command.extend(["--modules", modules])
    use_host = any(flag in args for flag in ("--prelude-telegram", "--host-prelude", "--prelude", "--library"))
    return command, use_host and "--profile" not in command


def main(swift, build, key, *args):
    root = Path(__file__).resolve().parents[2]
    target = Path(build) / "rust"
    if shared := os.environ.get("CARGO_TARGET_DIR"):
        checkout = hashlib.sha256(os.fsencode(root)).hexdigest()[:16]
        target = Path(shared).resolve() / f"loomc-{checkout}"
    requested = os.environ.get("CARGO_BUILD_TARGET")
    desktop = sys.platform == "darwin" and args[0] in {"test", "tree", "run", "budget", "profile", "validate", "query", "record", "shot", "bench", "previews", "task", "tool"}
    name = "loom-tools" if desktop else "loomc"
    manifest = root / "packages/Loom" / ("Devkit/gpui/Cargo.toml" if desktop else "rust/cli/Cargo.toml")
    stamp = Path(build) / ("desktop.key" if desktop else "compiler.key")
    options = ["--features", "desktop-tools", "--bin", name] if desktop else []
    if desktop:
        target /= "desktop"
    program = Path("release") / (name + (".exe" if os.name == "nt" else ""))

    def native_compiler():
        host = subprocess.check_output(["rustc", "--print", "host-tuple"], text=True).strip()
        if requested and requested not in (host, "host-tuple"):
            sys.exit(f"{name} runs on this machine: CARGO_BUILD_TARGET={requested} does not match {host}")
        return target / host / program

    def compiler_key(path):
        return json.dumps([key, requested, str(path.resolve())])

    saved = stamp.read_text() if stamp.is_file() else None
    default = target / program
    rust = default
    if requested or (saved and saved != compiler_key(default)):
        rust = native_compiler()
    if saved != compiler_key(rust) or not runnable(rust):
        if os.environ.get("LOOM_CLI_NO_BUILD") == "1":
            if desktop:
                print("loom-tools is missing or out of date. Rerun this command without LOOM_CLI_NO_BUILD.", file=sys.stderr)
                return 3
            print("the Rust compiler is out of date. Run tools/loom/loom check to rebuild it.", file=sys.stderr)
            return 3
        Path(build).mkdir(parents=True, exist_ok=True)
        built = build_compiler(manifest, target, *options)
        if not requested and built == default.resolve():
            rust = default
        elif rust == default:
            rust = native_compiler()
        if not runnable(rust) and rust.is_file() and built == target.resolve() / rust.relative_to(target):
            native = ["--target", rust.parent.parent.name] if rust != default else []
            subprocess.run(["cargo", "clean", "--manifest-path", manifest, "--target-dir", target, "--package",
                            "loom-gpui" if desktop else "loom-cli",
                            "--locked", "--offline", "--release", "--quiet", *native], check=True,
                           cwd=manifest.parent if desktop else None)
            built = build_compiler(manifest, target, *options)
        if built != rust.resolve() or not runnable(rust):
            sys.exit(f"Cargo did not build a native {name} at {rust}")
        with tempfile.NamedTemporaryFile(mode="w", dir=build, delete=False) as fresh:
            fresh.write(compiler_key(rust))
        os.replace(fresh.name, stamp)
    resources = Path(os.environ.get("LOOM_LAYOUT_RESOURCES", root / "packages/LoomTelegram/Sources/LoomTelegram/Resources"))
    modules = resources / "modules"
    command, use_host = arguments(args, root, modules)
    with tempfile.TemporaryDirectory(dir=build) as scratch:
        if use_host:
            profile = Path(build) / ("profile-" + key)
            skins = requested_skins(args, root / "skins")
            if skins or not key or (desktop and os.environ.get("LOOM_BIN")) or "LOOM_SKIN_SOURCE" in os.environ or "LOOM_LAYOUT_RESOURCES" in os.environ:
                profile = Path(scratch) / "skin"
            if not profile.is_dir():
                staged = Path(scratch) / "profile"
                export(swift, staged, modules)
                if skins:
                    add_skins(swift, staged, modules, skins)
                for file in staged.rglob("*"):
                    if file.is_file():
                        file.chmod(0o444)
                try:
                    staged.rename(profile)
                except OSError:
                    if not profile.is_dir():
                        raise
            command.extend(["--profile", profile])
        return subprocess.run([rust, *command]).returncode


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        sys.exit(main(*sys.argv[1:]))
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
    except KeyboardInterrupt:
        sys.exit(130)
    except OSError as error:
        sys.exit(str(error))
