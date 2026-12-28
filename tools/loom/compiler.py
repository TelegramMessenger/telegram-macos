import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def export(swift, destination, modules):
    env = dict(os.environ)
    env.pop("LOOM_DEVELOPER_CLI", None)
    subprocess.run([swift, "export-profile", destination, "--host-prelude"], env=env,
                   stdout=subprocess.DEVNULL, check=True)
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


def build_compiler(manifest, target):
    messages = subprocess.check_output(["cargo", "build", "--manifest-path", manifest, "--target-dir", target,
                                        "--locked", "--offline", "--release", "--quiet", "-j", "4",
                                        "--message-format=json-render-diagnostics"])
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


def main(swift, build, key, *args):
    root = Path(__file__).resolve().parents[2]
    target = Path(build) / "rust"
    if shared := os.environ.get("CARGO_TARGET_DIR"):
        checkout = hashlib.sha256(os.fsencode(root)).hexdigest()[:16]
        target = Path(shared) / f"loomc-{checkout}"
    requested = os.environ.get("CARGO_BUILD_TARGET")
    program = Path("release") / ("loomc.exe" if os.name == "nt" else "loomc")

    def native_compiler():
        host = subprocess.check_output(["rustc", "--print", "host-tuple"], text=True).strip()
        if requested and requested not in (host, "host-tuple"):
            sys.exit(f"loomc runs on this machine: CARGO_BUILD_TARGET={requested} does not match {host}")
        return target / host / program

    def compiler_key(path):
        return json.dumps([key, requested, str(path.resolve())])

    manifest = root / "packages/Loom/rust/cli/Cargo.toml"
    stamp = Path(build) / "compiler.key"
    saved = stamp.read_text() if stamp.is_file() else None
    default = target / program
    rust = default
    if requested or (saved and saved != compiler_key(default)):
        rust = native_compiler()
    if not rust.is_file() or saved != compiler_key(rust):
        if os.environ.get("LOOM_CLI_NO_BUILD") == "1":
            print("the Rust compiler is out of date. Run tools/loom/loom check to rebuild it.", file=sys.stderr)
            return 3
        built = build_compiler(manifest, target)
        if not requested and built == default.resolve():
            rust = default
        elif rust == default:
            rust = native_compiler()
        if built != rust.resolve() or not rust.is_file():
            sys.exit(f"Cargo did not build a native loomc at {rust}")
        with tempfile.NamedTemporaryFile(mode="w", dir=build, delete=False) as fresh:
            fresh.write(compiler_key(rust))
        os.replace(fresh.name, stamp)
    modules = root / "packages/LoomTelegram/Sources/LoomTelegram/Resources/modules"
    command = list(args)
    if command[0] in {"fuzz", "fuzz-run", "fuzz-input"}:
        return subprocess.run([rust, *command]).returncode
    host_command = command[0] in {"check", "lsp"}
    if host_command:
        if "--repo" not in command:
            command.extend(["--repo", root])
    elif "--modules" not in command:
        command.extend(["--modules", modules])
    use_host = host_command or any(flag in args for flag in ("--prelude-telegram", "--host-prelude", "--prelude", "--library"))
    with tempfile.TemporaryDirectory(dir=build) as scratch:
        if use_host and "--profile" not in args:
            profile = Path(build) / ("profile-" + key)
            if "LOOM_SKIN_SOURCE" in os.environ:
                profile = Path(scratch) / "skin"
            if not profile.is_dir():
                staged = Path(scratch) / "profile"
                export(swift, staged, modules)
                try:
                    staged.rename(profile)
                except OSError:
                    if not profile.is_dir():
                        raise
            command.extend(["--profile", profile])
        return subprocess.run([rust, *command]).returncode


if __name__ == "__main__":
    try:
        sys.exit(main(*sys.argv[1:]))
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
    except OSError as error:
        sys.exit(str(error))
