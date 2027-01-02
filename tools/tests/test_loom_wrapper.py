import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

LOOM = Path(__file__).resolve().parents[1] / "loom"
TOOLS = ("bash", "sh", "git", "sed", "dirname", "mkdir", "cat", "sort", "cut", "mktemp", "rm", "mv", "cp", "touch", "python3")


def write_script(path, body):
    path.write_text("#!/bin/sh\n" + body, encoding="utf-8")
    path.chmod(0o755)


@unittest.skipIf(os.name == "nt", "the fake toolchain needs POSIX scripts and links")
class WrapperToolsTests(unittest.TestCase):
    def prepare_wrapper(self, folder, system="Linux", library="libloom_bridge.a"):
        root = Path(folder).resolve()
        (root / "tools/loom").mkdir(parents=True)
        shutil.copy(LOOM / "loom", root / "tools/loom/loom")
        shutil.copy(LOOM / "compiler.py", root / "tools/loom/compiler.py")
        write_script(root / "tools/loom/require-engine.sh", "exit 0\n")
        (root / "rust/app").mkdir(parents=True)
        (root / "rust/app/.gitignore").write_text("build/\n", encoding="utf-8")
        write_script(root / "rust/app/build.sh",
                     f'mkdir -p "$LOOM_RUST_LIBRARY"\necho built >> "$LOOM_RUST_LIBRARY/{library}"\n')
        for repository in (root, root / "packages/Loom"):
            repository.mkdir(parents=True, exist_ok=True)
            subprocess.run(["git", "init", "-q", str(repository)], check=True)
            subprocess.run(["git", "-C", str(repository), "config", "core.quotePath", "true"], check=True)
        path = root / "bin"
        path.mkdir()
        for tool in TOOLS:
            (path / tool).symlink_to(shutil.which(tool))
        write_script(path / "uname", f"echo {system}\n")
        write_script(path / "swift", 'case " $* " in *" --show-bin-path "*) echo "{}" ;; esac\n'.format(path))
        write_script(path / "loomc-telegram", 'echo "ran $*"\n')
        return root, path

    def prepare_cargo(self, root, path):
        output = root / "compiler"
        (output / "release").mkdir(parents=True)
        write_script(path / "cargo", '''
set -eu
echo "cargo $*" >&2
manifest="$3"
while [ "$1" != --target-dir ]; do shift; done
mkdir -p "$2"
cp -R "$HOME/compiler/." "$2"
case " $* " in *" --message-format=json-render-diagnostics "*) ;; *) exit 0 ;; esac
python3 - "$manifest" "$2" <<'PY'
import json, os, sys
from pathlib import Path
target = os.getenv("CARGO_BUILD_TARGET") or os.getenv("CONFIGURED_TARGET", "")
program = Path(sys.argv[2]) / target / "release/loomc"
print(json.dumps(dict(reason="compiler-artifact", manifest_path=sys.argv[1], executable=str(program.resolve()))))
PY
''')
        return output

    def test_rust_is_the_default_for_compile_and_check(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            target = root / "target"
            write_script(self.prepare_cargo(root, path) / "release/loomc", '''
for profile do :; done
[ -f "$profile/profile.json" ] || exit 8
echo "rust $*"
''')
            write_script(path / "rustc", "echo x86_64-unknown-linux-gnu")
            modules = root / "packages/LoomTelegram/Sources/LoomTelegram/Resources/modules"
            commands = [(("check", "--json"), f"check --json --repo {root}"),
                        (("compile", "page.loom"), f"page.loom --host-prelude --modules {modules}")]
            for host in ("loomc-telegram", "custom-host"):
                write_script(path / host, '''
echo "$0 $*" >&2
[ "$1" = export-profile ] || exit 9
mkdir -p "$2" && echo '{}' > "$2/profile.json"
''')
                env = dict(PATH=str(path), HOME=str(root), CARGO_TARGET_DIR=str(target))
                if host == "custom-host":
                    env["LOOM_BIN"] = str(path / host)
                for index, (args, expected) in enumerate(commands):
                    cli = [str(root / "tools/loom/loom"), *args]
                    result = subprocess.run(cli, env=env, capture_output=True, text=True, check=True)
                    self.assertTrue(result.stdout.startswith(f"rust {expected} --profile "), result.stdout)
                    self.assertEqual("cargo build" in result.stderr, index == 0)
                    if index and "LOOM_BIN" not in env:
                        self.assertEqual(result.stderr, "")
                    else:
                        self.assertIn(f"{path / host} export-profile ", result.stderr)
                        self.assertTrue(result.stderr.endswith(" --host-prelude\n"), result.stderr)

    def test_compile_uses_the_native_target_even_with_an_old_compiler_beside_it(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            target = root / "rust output"
            host = "x86_64-unknown-linux-gnu"
            output = self.prepare_cargo(root, path)
            (output / host / "release").mkdir(parents=True)
            write_script(path / "rustc", f"echo {host}")
            write_script(output / "release/loomc", 'echo default')
            write_script(output / host / "release/loomc", 'echo native')
            env = dict(PATH=str(path), HOME=str(root), CARGO_TARGET_DIR=str(target))
            cli = [str(root / "tools/loom/loom"), "page.loom"]
            for options, wanted in [({}, "default"), ({"CARGO_BUILD_TARGET": host}, "native"),
                                    ({"CONFIGURED_TARGET": host}, "native")]:
                for cached in ("0", "1"):
                    result = subprocess.run(cli, env=dict(env, **options, LOOM_CLI_NO_BUILD=cached),
                                            capture_output=True, text=True, check=True)
                    self.assertEqual(result.stdout.strip(), wanted)
                    self.assertEqual("cargo build" in result.stderr, cached == "0")

    def test_checkouts_sharing_a_target_keep_their_own_compilers(self):
        with tempfile.TemporaryDirectory() as folder:
            for name in ("A", "B"):
                root, path = self.prepare_wrapper(Path(folder) / name)
                write_script(self.prepare_cargo(root, path) / "release/loomc", f"echo {name}")
            for name, cached in [("A", "0"), ("B", "0"), ("A", "1"), ("A", "0"), ("B", "1")]:
                root = Path(folder).resolve() / name
                env = dict(PATH=str(root / "bin"), HOME=str(root), CARGO_TARGET_DIR="../shared target", LOOM_CLI_NO_BUILD=cached)
                result = subprocess.run([root / "tools/loom/loom", "page.loom"], cwd=root, env=env,
                                        capture_output=True, text=True, check=True)
                self.assertEqual(result.stdout.strip(), name)
            self.assertEqual(len(list((Path(folder) / "shared target").rglob("loomc"))), 2)

    def test_language_server_fuzzer_and_help_use_rust_on_every_system(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            target = root / "target"
            write_script(self.prepare_cargo(root, path) / "release/loomc", 'echo "rust $*"')
            write_script(path / "loomc-telegram", 'mkdir -p "$2" && echo {} > "$2/profile.json"')
            for system in ("linux-gnu", "darwin"):
                env = dict(PATH=str(path), HOME=str(root), OSTYPE=system, CARGO_TARGET_DIR=str(target))
                for args in [("lsp",), ("fuzz-input", "json", "7", "0", "1"), ("help",)]:
                    with self.subTest(system=system, args=args):
                        result = subprocess.run([str(root / "tools/loom/loom"), *args], env=env, capture_output=True, text=True, check=True)
                        if args == ("help",):
                            self.assertTrue(result.stdout.endswith("\nrust help\n"), result.stdout)
                        else:
                            self.assertIn(f"rust {' '.join(args)} --repo {root} --profile ", result.stdout)
                        self.assertNotIn("--modules", result.stdout)

    def run_wrapper(self, root, path, **environment):
        return subprocess.run(
            [str(path / "bash"), str(root / "tools/loom/loom"), "contracts"],
            env=dict(environment, PATH=str(path), HOME=str(root)), capture_output=True, text=True)

    def test_builds_and_reuses_the_cli_without_shasum(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            for environment in ({}, {"LOOM_CLI_NO_BUILD": "1"}):
                with self.subTest(environment):
                    result = self.run_wrapper(root, path, **environment)
                    self.assertEqual((result.returncode, result.stdout), (0, "ran contracts\n"), result.stderr)

    def test_invalid_cached_swift_host_is_not_reported_ready(self):
        for damage in ("empty", "directory", "not executable", "missing"):
            with self.subTest(damage=damage), tempfile.TemporaryDirectory() as folder:
                root, path = self.prepare_wrapper(folder)
                program = path / "loomc-telegram"
                cli = [str(path / "bash"), str(root / "tools/loom/loom")]
                env = dict(PATH=str(path), HOME=str(root))

                def run(command, **flags):
                    return subprocess.run(cli + [command], env=dict(env, **flags), capture_output=True, text=True)

                self.assertEqual(run("contracts").returncode, 0)
                self.assertEqual(run("--print-bin-path", LOOM_CLI_NO_BUILD="1").stdout.strip(), str(program))
                cache = root / "packages/LoomTelegram/.build/devtools"
                stamp, key = cache / "loomc-telegram.stamp", cache / "loomc-telegram.stamp.key"
                bridge = cache / "bridge/libloom_bridge.a"
                saved = [file.read_bytes() for file in (stamp, key, bridge)]
                if damage == "empty":
                    program.write_bytes(b"")
                elif damage == "not executable":
                    program.chmod(0o644)
                else:
                    program.unlink()
                    if damage == "directory":
                        program.mkdir()

                for command in ("--print-bin-path", "contracts"):
                    checked = run(command, LOOM_CLI_NO_BUILD="1")
                    self.assertEqual((checked.returncode, checked.stdout), (3, ""), checked.stderr)
                self.assertEqual([file.read_bytes() for file in (stamp, key, bridge)], saved)

                self.assertEqual(run("--print-bin-path").returncode, 1)
                self.assertFalse(stamp.exists())
                self.assertEqual(key.read_text(), "")
                if damage == "directory":
                    program.rmdir()
                write_script(program, 'echo "ran $*"\n')
                self.assertEqual(run("contracts").returncode, 0)
                self.assertEqual(run("--print-bin-path", LOOM_CLI_NO_BUILD="1").stdout.strip(), str(program))

    def test_cache_follows_the_effective_rust_flags(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            key = root / "packages/LoomTelegram/.build/devtools/loomc-telegram.stamp.key"
            self.assertEqual(self.run_wrapper(root, path).returncode, 0)
            for flags in (dict(RUSTFLAGS=""), dict(RUSTFLAGS="--cfg=one"), dict(RUSTFLAGS="--cfg=two"),
                          dict(CARGO_ENCODED_RUSTFLAGS="--cfg=two"), dict(CARGO_ENCODED_RUSTFLAGS="--cfg\x1fthree"),
                          dict(CARGO_ENCODED_RUSTFLAGS=""), dict(RUSTFLAGS="")):
                with self.subTest(flags=flags):
                    previous = key.read_text()
                    self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1", **flags).returncode, 3)
                    self.assertEqual(key.read_text(), previous)
                    self.assertEqual(self.run_wrapper(root, path, **flags).returncode, 0)
                    self.assertRegex(key.read_text(), r"^[0-9a-f]{40,64}$")
                    if "CARGO_ENCODED_RUSTFLAGS" in flags:
                        flags = dict(flags, RUSTFLAGS="--cfg=ignored")
                    self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1", **flags).returncode, 0)

    def test_cache_requires_the_installed_bridge_for_the_host(self):
        for system, name in (("Darwin", "libloom_bridge.dylib"), ("Linux", "libloom_bridge.a"),
                             ("MINGW64_NT", "loom_bridge.lib")):
            with self.subTest(system=system), tempfile.TemporaryDirectory() as folder:
                root, path = self.prepare_wrapper(folder, system, name)
                bridge = root / "packages/LoomTelegram/.build/devtools/bridge" / name
                self.assertEqual(self.run_wrapper(root, path).returncode, 0)
                self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1").returncode, 0)
                temporary = bridge.rename(bridge.with_name(name + ".XXXXXX"))
                self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1").returncode, 3)
                temporary.unlink()
                self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1").returncode, 3)
                other = "loom_bridge.lib" if system == "Linux" else "libloom_bridge.a"
                bridge.with_name(other).write_bytes(b"other")
                self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1").returncode, 3)
                bridge.touch()
                self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1").returncode, 3)
                overridden = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1", LOOM_BIN=str(path / "loomc-telegram"))
                self.assertEqual(overridden.returncode, 0)

    def test_failed_swift_rebuild_does_not_reuse_the_old_key_with_the_new_bridge(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            self.assertEqual(self.run_wrapper(root, path).returncode, 0)
            self.assertEqual(self.run_wrapper(root, path, LOOM_FORCE_BUILD="1", LOOM_CLI_NO_BUILD="1").returncode, 3)
            write_script(path / "swift", "exit 1\n")
            self.assertEqual(self.run_wrapper(root, path, LOOM_FORCE_BUILD="1", RUSTFLAGS="--cfg=new").returncode, 1)
            bridge = root / "packages/LoomTelegram/.build/devtools/bridge/libloom_bridge.a"
            self.assertEqual(bridge.read_text(), "built\nbuilt\n")
            self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1").returncode, 3)

    def test_forced_swift_build_failure_removes_even_a_matching_stamp(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            self.assertEqual(self.run_wrapper(root, path).returncode, 0)
            self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1").returncode, 0)
            cache = root / "packages/LoomTelegram/.build/devtools"
            stamp = cache / "loomc-telegram.stamp"
            self.assertEqual(stamp.read_text(), str(path / "loomc-telegram"))
            write_script(path / "swift", "exit 1\n")
            self.assertEqual(self.run_wrapper(root, path, LOOM_FORCE_BUILD="1").returncode, 1)
            self.assertFalse(stamp.exists())
            self.assertEqual((cache / "loomc-telegram.stamp.key").read_text(), "")
            self.assertFalse(list(cache.glob("loomc-telegram.stamp.[0-9]*")))
            self.assertEqual(self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1").returncode, 3)

    def test_rust_comparison_scripts_do_not_invalidate_the_cli(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            script = root / "rust/widget-wire/compare_request.py"
            inputs = (root / "rust/input-context/tests/classes.txt", root / "rust/app/Cargo.toml",
                      script.with_name("compare.rs"), script.with_name("build.py"), script.parent / "src/compare.py")
            for source in (script, *inputs):
                source.parent.mkdir(parents=True, exist_ok=True)
                source.write_text("first\n", encoding="utf-8")
            subprocess.run(["git", "add", "--", script, *inputs], cwd=root, check=True)
            self.assertEqual(self.run_wrapper(root, path).returncode, 0)

            def check_cached():
                result = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                self.assertEqual((result.returncode, result.stdout), (0, "ran contracts\n"), result.stderr)

            script.write_text("second\n", encoding="utf-8")
            check_cached()
            subprocess.run(["git", "add", "--", script], cwd=root, check=True)
            check_cached()
            script.unlink()
            check_cached()
            subprocess.run(["git", "add", "--", script], cwd=root, check=True)
            check_cached()
            script.with_name("compare.py").write_text("new\n", encoding="utf-8")
            check_cached()

            for source in inputs:
                with self.subTest(source=source):
                    source.write_text("changed\n", encoding="utf-8")
                    result = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    source.write_text("first\n", encoding="utf-8")
                    self.assertEqual(result.returncode, 3, result.stderr)
                    check_cached()

    def test_only_standalone_rust_test_edits_reuse_the_cli(self):
        self.check_standalone("tests/request.rs")

    def test_only_standalone_rust_example_edits_reuse_the_cli(self):
        self.check_standalone("examples/compare.rs", "x86_64-unknown-linux-gnu")

    def test_bridge_dependencies_without_a_hash(self):
        self.check_standalone("tests/request.rs", "aarch64-apple-darwin")

    def test_nested_rust_modules_reuse_the_cli_only_when_unused(self):
        for relative in ("tests/position_suite/change_location_tests.rs", "examples/compare/speed.rs",
                         "tests/position_suite/support/mod.rs"):
            with self.subTest(relative=relative):
                self.check_standalone(relative)

    def check_standalone(self, relative, target=""):
        with tempfile.TemporaryDirectory(prefix="Cargo workspace ") as folder:
            darwin = target.endswith("-apple-darwin")
            if darwin:
                root, path = self.prepare_wrapper(folder, "Darwin", "libloom_bridge.dylib")
            else:
                root, path = self.prepare_wrapper(folder)
            test = root / "rust/widget-wire" / relative
            nested = test.parent / "common/mod.rs"
            source = root / "rust/app/src/lib.rs"
            deps = root / "rust/target" / target / "release/libtelegram_rust.d"
            bridge = root / "packages/Loom/rust/bridge/src/lib.rs"
            archive = deps.with_suffix(".dylib" if darwin else ".a")
            for file in (test, nested, source, deps, bridge):
                file.parent.mkdir(parents=True, exist_ok=True)
            (root / "rust/.gitignore").write_text("/target/\n")
            source.write_text("first")
            test.write_text("first")
            nested.write_text("first")
            bridge.write_text("bridge")
            archive.write_text("archive")
            report = root / "inputs"
            started = root / "packages/LoomTelegram/.build/devtools/loomc-telegram.stamp.key"
            with (root / "rust/app/build.sh").open("a") as build:
                build.write(f'if [ -f "{report}" ]; then touch -c -t 200001010000 "{started}"; cp "{report}" "{deps}"; fi\n')

            def rule(*inputs):
                return str(archive) + ": " + " ".join(str(p).replace(" ", "\\ ") for p in inputs) + "\n"

            module = source.with_name("module.rs")
            module.write_text("module")
            rustc = deps.parent / "deps" / ("telegram_rust.d" if darwin else "telegram_rust-1.d")
            rustc.parent.mkdir()
            write_script(path / "cargo", 'echo telegram_rust; echo loom_bridge\n')
            rustc.write_text(rule(source))
            (rustc.parent / "libunrelated-1.rlib").touch()
            (rustc.parent / "unrelated-1.d").write_text(rule(nested))
            (rustc.parent / "libloom_bridge-1.rlib").touch()
            (rustc.parent / "loom_bridge-1.d").write_text(rule(bridge, module))
            complete = rule(source, bridge, module)
            report.write_text(complete)
            subprocess.run(["git", "add", "--", test, nested, source], cwd=root, check=True)

            def cached(expected):
                result = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                self.assertEqual(result.returncode, expected, result.stderr)

            self.assertEqual(self.run_wrapper(root, path).returncode, 0)
            added = test.with_name("new.rs")
            added.write_text("new")
            cached(3)
            added.unlink()
            test.chmod(0o755)
            cached(3)
            test.chmod(0o644)
            test.write_text("second")
            cached(0)
            subprocess.run(["git", "add", "--", test], cwd=root, check=True)
            cached(0)
            partials = (rule(source, bridge, source.parent), rule(source, bridge))
            for partial in partials:
                deps.write_text(partial)
                cached(3)
            deps.write_text(complete)
            cached(0)
            if darwin:
                hashed = rustc.with_name("telegram_rust-1.d")
                for extra_input in (None, rustc, hashed):
                    with self.subTest(extra_input=extra_input):
                        for record in (rustc, hashed):
                            record.write_text(rule(source, test) if record == extra_input else rule(source))
                        self.assertEqual(self.run_wrapper(root, path, LOOM_FORCE_BUILD="1").returncode, 0)
                        test.write_text("third")
                        cached(3 if extra_input else 0)
                        test.write_text("second")
                hashed.unlink()
            test.unlink()
            cached(3)
            test.symlink_to(source)
            cached(3)
            test.unlink()
            test.write_text("second")
            source.write_text(f'include!("../../widget-wire/{relative}");')
            cached(3)
            report.write_text(rule(source, bridge, module, nested))
            self.assertEqual(self.run_wrapper(root, path).returncode, 0)
            nested.write_text("second")
            cached(3)
            nested.write_text("first")
            for info in (*partials, rule(source, bridge, module, test), rule(source, bridge, module, test.parent),
                         complete + "other: foo\n", rule(source), complete.rstrip(), None):
                with self.subTest(info=info):
                    test.write_text("second")
                    if info is None:
                        report.unlink()
                        deps.unlink()
                    else:
                        report.write_text(info)
                    self.assertEqual(self.run_wrapper(root, path, LOOM_FORCE_BUILD="1").returncode, 0)
                    cached(0)
                    test.write_text("third")
                    cached(3)
            test.write_text("second")
            deps.write_text(complete)
            self.assertEqual(self.run_wrapper(root, path, LOOM_FORCE_BUILD="1").returncode, 0)
            cached(0)
            test.write_text("third")
            cached(3)

    def test_cache_follows_the_native_mac_color_target(self):
        for system, library, environment, native in (
            ("Darwin", "libloom_bridge.dylib", {}, True),
            ("Darwin", "libloom_bridge.dylib", dict(LOOM_PORTABLE="1"), False),
            ("Darwin", "libloom_bridge.dylib", dict(LOOM_PORTABLE="1", TELEGRAM_ENGINE="engine"), True),
            ("Linux", "libloom_bridge.a", {}, False),
            ("MINGW64_NT", "loom_bridge.lib", {}, False),
        ):
            with self.subTest(system=system, environment=environment), tempfile.TemporaryDirectory() as folder:
                root, path = self.prepare_wrapper(folder, system, library)

                def run(expected=0, **flags):
                    result = self.run_wrapper(root, path, **environment, **flags)
                    self.assertEqual(result.returncode, expected, result.stderr)

                for name, needed in (("Package.swift", native), ("Sources/PlatformColorMac/Color.swift", native),
                                     ("Sources/PlatformAudioMac/Audio.swift", False)):
                    with self.subTest(source=name):
                        source = root / "packages/PlatformMac" / name
                        source.parent.mkdir(parents=True, exist_ok=True)
                        source.write_text("first\n", encoding="utf-8")
                        subprocess.run(["git", "-C", str(root), "add", "--", str(source)], check=True)
                        run()
                        run(LOOM_CLI_NO_BUILD="1")
                        source.write_text("second\n", encoding="utf-8")
                        run(3 if needed else 0, LOOM_CLI_NO_BUILD="1")
                        run()
                        run(LOOM_CLI_NO_BUILD="1")
                        source.unlink()
                        run(3 if needed else 0, LOOM_CLI_NO_BUILD="1")

    def test_invalidates_cache_after_edits_and_deletions(self):
        names = ("Words.swift", "Space File.swift", "Слово.swift",
                 "Line\nBreak.swift", "Текст с пробелами.swift")
        cases = [("Loom", name) for name in names]
        cases += [(package, "Sample.swift") for package in
                  ("PlatformServices", "Strings", "LoomCompilerXPC")]
        cases += [("Strings", "Слово.swift"), ("PlatformServices", "Line\nBreak.swift")]
        for package, name in cases:
            for tracked in (True, False):
                with self.subTest(package=package, name=name, tracked=tracked), tempfile.TemporaryDirectory() as folder:
                    root, path = self.prepare_wrapper(folder)
                    repository = root / "packages/Loom" if package == "Loom" else root
                    relative = Path("Sources") / name
                    if package != "Loom":
                        relative = Path("packages") / package / relative
                    source = repository / relative
                    source.parent.mkdir(parents=True, exist_ok=True)
                    source.write_text("first\n", encoding="utf-8")
                    if tracked:
                        subprocess.run(["git", "-C", str(repository), "add", "--", str(relative)], check=True)
                    source.write_text("second\n", encoding="utf-8")
                    built = self.run_wrapper(root, path)
                    self.assertEqual((built.returncode, built.stdout), (0, "ran contracts\n"), built.stderr)
                    unchanged = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    source.write_text("third\n", encoding="utf-8")
                    changed = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    rebuilt = self.run_wrapper(root, path)
                    self.assertEqual((rebuilt.returncode, rebuilt.stdout), (0, "ran contracts\n"), rebuilt.stderr)
                    after_rebuild = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    source.unlink()
                    deleted = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    self.assertEqual(
                        (unchanged.returncode, changed.returncode, after_rebuild.returncode, deleted.returncode),
                        (0, 3, 0, 3))


if __name__ == "__main__":
    unittest.main()
