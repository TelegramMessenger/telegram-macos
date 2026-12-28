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


def main(swift, build, key, *args):
    root = Path(__file__).resolve().parents[2]
    target = Path(build) / "rust"
    if shared := os.environ.get("CARGO_TARGET_DIR"):
        checkout = hashlib.sha256(os.fsencode(root)).hexdigest()[:16]
        target = Path(shared) / f"loomc-{checkout}"
    output = target
    if requested := os.environ.get("CARGO_BUILD_TARGET"):
        host = subprocess.check_output(["rustc", "--print", "host-tuple"], text=True).strip()
        if requested not in (host, "host-tuple"):
            sys.exit(f"loomc runs on this machine: CARGO_BUILD_TARGET={requested} does not match {host}")
        output = target / host
    rust = output / "release" / ("loomc.exe" if os.name == "nt" else "loomc")
    compiler_key = json.dumps([key, str(rust.resolve())])
    manifest = root / "packages/Loom/rust/cli/Cargo.toml"
    stamp = Path(build) / "compiler.key"
    if not rust.is_file() or not stamp.exists() or stamp.read_text() != compiler_key:
        if os.environ.get("LOOM_CLI_NO_BUILD") == "1":
            print("the Rust compiler is out of date. Run tools/loom/loom check to rebuild it.", file=sys.stderr)
            return 3
        subprocess.run(["cargo", "build", "--manifest-path", manifest, "--target-dir", target,
                        "--locked", "--offline", "--release", "--quiet", "-j", "4"], check=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=build, delete=False) as fresh:
            fresh.write(compiler_key)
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
