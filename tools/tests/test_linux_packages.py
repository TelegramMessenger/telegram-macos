import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
loader = importlib.machinery.SourceFileLoader("test_linux_packages_tool", str(TOOLS / "test-linux-packages"))
spec = importlib.util.spec_from_loader(loader.name, loader)
tool = importlib.util.module_from_spec(spec)
loader.exec_module(tool)

SWIFT = """#!/bin/sh
[ "$1" = swift ] && shift
[ "$1" = --version ] && echo "Swift version 1" && exit 0
if [ "$1" = package ] && [ "$2" = --manifest-cache ] && [ "$3" = none ] && [ "$4" = --package-path ] && [ "$6" = --scratch-path ]; then
    case "$8 $9 ${10}" in
    "describe --type json")
        if [ -f "$5/describe.json" ]; then cat "$5/describe.json"; else echo '{"products":[]}'; fi
        exit;;
    "show-dependencies --format json") cat "$5/graph.json"; exit $?;;
    esac
fi
if [ "$1" = package ] && [ "$2" = --manifest-cache ] && [ "$3" = none ] && [ "$4" = --package-path ] && [ "$6" = --scratch-path ] && [ "$8" = dump-package ]; then
    echo "dump $5" >> "$(dirname "$0")/dumps"
    if [ -f "$5/manifest.json" ]; then
        cat "$5/manifest.json"
        exit 0
    fi
    exit 1
fi
echo "$@" >> "$(dirname "$0")/calls"
case "$3" in
*/Broken) exit 1;;
*/Crashing) [ -e "$0.crashed" ] || { touch "$0.crashed"; exit 139; };;
esac
"""

WIN_SWIFT = """import sys
from pathlib import Path
args = sys.argv[1:]
if args and args[0] == "swift":
    args = args[1:]
if args and args[0] == "--version":
    print("Swift version 1")
    sys.exit(0)
here = Path(__file__).resolve().parent
if args[:4] == ["package", "--manifest-cache", "none", "--package-path"] and args[5:6] == ["--scratch-path"]:
    if args[7:] == ["describe", "--type", "json"]:
        desc = Path(args[4]) / "describe.json"
        sys.stdout.buffer.write(desc.read_bytes() if desc.is_file() else b'{"products":[]}')
        sys.exit(0)
    if args[7:] == ["show-dependencies", "--format", "json"]:
        graph = Path(args[4]) / "graph.json"
        if graph.is_file():
            sys.stdout.buffer.write(graph.read_bytes())
            sys.exit(0)
        sys.exit(1)
if len(args) >= 8 and args[0] == "package" and args[1] == "--manifest-cache" and args[2] == "none" and args[3] == "--package-path" and args[5] == "--scratch-path" and args[7] == "dump-package":
    with open(here / "dumps", "a", encoding="utf-8") as handle:
        handle.write(f"dump {args[4]}\\n")
    manifest = Path(args[4]) / "manifest.json"
    if manifest.is_file():
        sys.stdout.buffer.write(manifest.read_bytes())
        sys.exit(0)
    sys.exit(1)
with open(here / "calls", "a", encoding="utf-8") as handle:
    handle.write(" ".join(args) + "\\n")
target = Path(args[2]).name if len(args) > 2 else ""
if target == "Broken":
    sys.exit(1)
if target == "Crashing":
    flag = Path(__file__).with_suffix(".crashed")
    if not flag.exists():
        flag.touch()
        sys.exit(139)
"""


class ScriptTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="пакеты-")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        for name in ["First", "Second", "Broken", "Crashing"]:
            (self.root / "packages" / name).mkdir(parents=True)
            (self.root / "packages" / name / "Package.swift").touch()
        (self.root / "tools").mkdir()
        if sys.platform == "win32":
            self.swift = self.root / "container.py"
            self.swift.write_text(WIN_SWIFT, encoding="utf-8")
            self.prefix = f'"{Path(sys.executable).as_posix()}" "{self.swift.as_posix()}"'
        else:
            self.swift = self.root / "container"
            self.swift.write_text(SWIFT)
            self.swift.chmod(0o755)
            self.prefix = str(self.swift)
        self.record("First", "Second")
        for patch in [mock.patch.object(tool, "ROOT", self.root), mock.patch.object(tool.os, "environ", tool.os.environ.copy())]:
            patch.start()
            self.addCleanup(patch.stop)
        tool.os.environ.pop("GITHUB_STEP_SUMMARY", None)
        tool.os.environ.pop("TELEGRAM_ENGINE", None)

    def record(self, *names, engine=(), only={}):
        (self.root / tool.LIST).write_text(json.dumps({"packages": names, "engine": engine, "only": only, "blocked": {"Camera": "needs a camera"}}))

    def test_a_missing_toolchain_is_named_without_a_traceback(self):
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors), self.assertRaises(SystemExit) as raised:
            tool.main(["--prefix", "no-such-toolchain-runner"])
        self.assertEqual(raised.exception.code, 2)
        self.assertIn("cannot run no-such-toolchain-runner swift --version", errors.getvalue())

    def run_tool(self, *arguments):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = tool.main(["--prefix", self.prefix, *arguments])
        return code, output.getvalue()

    def git(self, *arguments):
        subprocess.run(["git", "-C", str(self.root), "-c", "user.name=t", "-c", "user.email=", *arguments], check=True, stdout=subprocess.DEVNULL)

    def test_builds_every_listed_package_through_the_prefix(self):
        code, output = self.run_tool()
        self.assertEqual(code, 0)
        calls = (self.root / "calls").read_text(encoding="utf-8").splitlines()
        self.assertEqual([call.split(" --scratch-path")[0] for call in calls], [f"build --package-path {self.root / 'packages' / name}" for name in ["First", "Second"]])
        self.assertIn("2 of 2 packages build whole.", output)
        self.assertIn("- Camera: needs a camera", output)

    @unittest.skipUnless(sys.platform == "win32", "Windows command paths")
    def test_windows_prefix_preserves_backslashes(self):
        nested = self.root / "nested"
        nested.mkdir()
        (nested / "runner.py").write_text(WIN_SWIFT, encoding="utf-8")
        self.prefix = f'"{sys.executable}" nested\\runner.py'
        previous = Path.cwd()
        try:
            os.chdir(self.root)
            code, output = self.run_tool("First")
        finally:
            os.chdir(previous)
        self.assertEqual(code, 0)
        self.assertIn("1 of 1 packages build whole.", output)
        self.assertIn("build --package-path", (nested / "calls").read_text(encoding="utf-8"))

    def test_packages_of_the_engine_are_built_only_with_it(self):
        self.record("First", engine=["Second"])
        self.assertRegex(self.run_tool()[1], r"1 of 1 packages(.|\n)*Not built without TELEGRAM_ENGINE.*\n\n- Second")
        tool.os.environ["TELEGRAM_ENGINE"] = "/engine"
        output = self.run_tool()[1]
        self.assertRegex(output, r"\| First .*\n\| Second .*")
        self.assertNotIn("Not built without", output)

    def test_explicit_packages_are_reported_once_and_not_as_skipped(self):
        other = "windows" if tool.PLATFORM == "linux" else "linux"
        self.record("First", "Broken", engine=["Second", "Crashing"], only={"First": other, "Broken": other})
        summary = self.root / "summary.md"
        tool.os.environ["GITHUB_STEP_SUMMARY"] = str(summary)
        code, output = self.run_tool("Second", "First", "Second")
        self.assertEqual(code, 0)
        self.assertEqual(output.count("Building Second\n"), 1)
        self.assertLess(output.index("Building Second"), output.index("Building First"))
        for report in (output, summary.read_text(encoding="utf-8")):
            self.assertIn("2 of 2 packages build whole.", report)
            self.assertIn(f"Not made for {tool.PLATFORM.capitalize()}, not built:\n\n- Broken\n", report)
            self.assertRegex(report, r"Not built without TELEGRAM_ENGINE.*\n\n- Crashing\n")

    def test_explicit_selection_can_leave_no_default_exclusions(self):
        other = "windows" if tool.PLATFORM == "linux" else "linux"
        self.record("First", engine=["Second"], only={"First": other})
        code, output = self.run_tool("First", "Second")
        self.assertEqual(code, 0)
        self.assertNotIn("Not made for", output)
        self.assertNotIn("Not built without", output)

    def test_a_part_that_is_left_out_is_named(self):
        listed = {"packages": ["First", "Second"], "engine": [], "blocked": {}, "partial": {"Second": {"needs": "libraries/*/film.h", "skips": "its helper needs the film library"}}}
        (self.root / tool.LIST).write_text(json.dumps(listed))
        code, output = self.run_tool()
        self.assertEqual(code, 0)
        self.assertIn("SKIPPED in Second: its helper needs the film library\n", output)
        self.assertRegex(output, r"\| Second \| \d+ \| built in part, the rest SKIPPED \|(.|\n)*1 of 2 packages build whole.")
        (self.root / "libraries/x64").mkdir(parents=True)
        (self.root / "libraries/x64/film.h").touch()
        output = self.run_tool()[1]
        self.assertNotIn("SKIPPED", output)
        self.assertIn("2 of 2 packages build whole.", output)
        self.assertFalse((self.root / "dumps").exists())

    def write_manifest(self, package, content):
        path = self.root / "packages" / package / "manifest.json"
        path.write_text(content if isinstance(content, str) else json.dumps(content), encoding="utf-8")

    def test_partial_manifest_targets_detect_foreign_arch_and_missing_targets(self):
        (self.root / "packages" / "MediaDecodeXPC").mkdir(parents=True)
        (self.root / "packages" / "MediaDecodeXPC" / "Package.swift").touch()
        foreign = self.root / "core-xprojects/ffmpeg/build/arm64/include/libavformat"
        foreign.mkdir(parents=True)
        (foreign / "avformat.h").touch()
        required = ["MediaDecodeService", "MediaDecodeStandbyService", "MediaDecodeSession", "MediaDecodeSessionTests"]
        listed = {"packages": ["First", "MediaDecodeXPC"], "engine": [], "blocked": {}, "partial": {"MediaDecodeXPC": {"targets": required, "skips": "its helper needs matching FFmpeg"}}}
        (self.root / tool.LIST).write_text(json.dumps(listed))

        self.write_manifest("MediaDecodeXPC", {"targets": [{"name": "MediaDecodeXPC"}, {"name": "MediaDecodeServer"}]})
        code, output = self.run_tool("First", "MediaDecodeXPC")
        self.assertEqual(code, 0)
        self.assertIn("SKIPPED in MediaDecodeXPC: its helper needs matching FFmpeg\n", output)
        self.assertIn("1 of 2 packages build whole.", output)

        dumps = (self.root / "dumps").read_text(encoding="utf-8").splitlines()
        self.assertEqual(dumps, [f"dump {self.root / 'packages' / 'MediaDecodeXPC'}"])

        self.write_manifest("MediaDecodeXPC", {"targets": [{"name": name} for name in required[:-1]]})
        code, output = self.run_tool("MediaDecodeXPC")
        self.assertEqual(code, 0)
        self.assertIn("built in part, the rest SKIPPED", output)
        self.assertIn("0 of 1 packages build whole.", output)

        self.write_manifest("MediaDecodeXPC", {"targets": [{"name": name} for name in ["MediaDecodeXPC", *required]]})
        code, output = self.run_tool("MediaDecodeXPC")
        self.assertEqual(code, 0)
        self.assertNotIn("SKIPPED", output)
        self.assertIn("1 of 1 packages build whole.", output)

    def test_the_build_rechecks_conditional_targets_when_they_appear(self):
        listed = {"packages": ["First", "Second"], "engine": [], "blocked": {}, "partial": {"Second": {"targets": ["Client"], "skips": "needs client"}}}
        (self.root / tool.LIST).write_text(json.dumps(listed))
        self.write_manifest("Second", {"targets": []})
        self.assertIn("1 of 2 packages build whole.", self.run_tool()[1])
        self.write_manifest("Second", {"targets": [{"name": "Client"}]})
        self.assertIn("2 of 2 packages build whole.", self.run_tool()[1])
        calls = (self.root / "calls").read_text(encoding="utf-8").splitlines()
        for option in ("--manifest-cache none", "--disable-build-manifest-caching"):
            self.assertEqual([option in call for call in calls], [False, True, False, True])

    def test_partial_manifest_fails_closed_on_unreadable_or_invalid_output(self):
        listed = {"packages": ["Second"], "engine": [], "blocked": {}, "partial": {"Second": {"targets": ["Helper"], "skips": "needs helper"}}}
        (self.root / tool.LIST).write_text(json.dumps(listed))

        code, output = self.run_tool("Second")
        self.assertEqual(code, 0)
        self.assertIn("built in part, the rest SKIPPED", output)
        self.assertIn("0 of 1 packages build whole.", output)

        for bad in ["not-json{", json.dumps(["Helper"]), json.dumps({"name": "Second"}), json.dumps({"targets": [{"name": 123}, "Helper"]})]:
            self.write_manifest("Second", bad)
            code, output = self.run_tool("Second")
            self.assertEqual(code, 0)
            self.assertIn("built in part, the rest SKIPPED", output)
            self.assertIn("0 of 1 packages build whole.", output)

        (self.root / "packages" / "Second" / "manifest.json").write_bytes(b"\xff\xfe{}")
        code, output = self.run_tool("Second")
        self.assertEqual(code, 0)
        self.assertIn("built in part, the rest SKIPPED", output)
        self.assertIn("0 of 1 packages build whole.", output)

        with mock.patch.object(tool.subprocess, "run", side_effect=subprocess.TimeoutExpired(["swift"], 120)):
            self.assertEqual(tool.skipped("Second", listed, ["swift"]), "needs helper")
        self.assertEqual(tool.skipped("Second", listed, ["no-such-swift-runner"]), "needs helper")

    def test_partial_without_targets_or_needs_fails_closed(self):
        listed = {"packages": ["Second"], "engine": [], "blocked": {}, "partial": {"Second": {"skips": "unknown state"}}}
        (self.root / tool.LIST).write_text(json.dumps(listed))
        self.assertEqual(tool.skipped("Second", listed), "unknown state")
        listed["partial"]["Second"]["targets"] = []
        self.assertEqual(tool.skipped("Second", listed), "unknown state")
        listed["partial"]["Second"]["targets"] = [{}]
        self.assertEqual(tool.skipped("Second", listed), "unknown state")
        listed["partial"]["Second"] = {"targets": ["Helper"], "needs": 123, "skips": "unknown state"}
        self.assertEqual(tool.skipped("Second", listed), "unknown state")

    def test_a_package_of_one_system_is_built_only_there(self):
        self.record("Broken", "First", engine=["Second"], only={"Broken": "linux", "Second": "windows"})
        tool.os.environ["TELEGRAM_ENGINE"] = "/engine"
        for platform, result, built, skipped in [("linux", 1, "First", "Second"), ("windows", 0, "Second", "Broken")]:
            with mock.patch.object(tool, "PLATFORM", platform):
                code, output = self.run_tool()
                self.assertEqual(code, result)
                self.assertRegex(output, rf"\| {built} \| \d+ \| built \|")
                self.assertNotIn(f"Building {skipped}", output)
                self.assertRegex(output, rf"Not made for {platform.capitalize()}, not built:\n\n- {skipped}\n")
                self.assertEqual(self.run_tool("First")[0], 0)

    def swift_product(self, name, kind, dependency):
        packages = self.root / "packages"
        package = packages / name
        package.mkdir(exist_ok=True)
        (package / "Package.swift").touch()
        (package / "describe.json").write_text(json.dumps({"products": [{"name": "Product", "type": kind}]}))
        node = {"path": str(packages / dependency), "dependencies": []}
        nested = {"path": str(packages / "Transitive"), "dependencies": [node]}
        (package / "graph.json").write_text(json.dumps({"path": str(package), "dependencies": [nested]}))
        if dependency == "TelegramRust":
            (packages / dependency).mkdir(exist_ok=True)
            self.bridge_link(present=True)

    def bridge_link(self, *, present):
        settings = [{"tool": "linker", "kind": {"linkedLibrary": {"_0": "loom_bridge"}}}] if present else []
        self.write_manifest("TelegramRust", {"targets": [{"name": "TelegramRust", "settings": settings}]})

    def bridge(self, exit_code=0):
        manifest = self.root / "packages/Loom/rust/bridge/Cargo.toml"
        manifest.parent.mkdir(parents=True)
        manifest.touch()
        script = self.root / "rust/app/build.sh"
        script.parent.mkdir(parents=True)
        script.write_text(
            "from pathlib import Path\n"
            "with Path('calls').open('a', encoding='utf-8') as calls: calls.write('bridge\\n')\n"
            f"raise SystemExit({exit_code})\n"
        )
        bash = mock.patch.object(tool, "bridge_bash", return_value=sys.executable)
        self.addCleanup(bash.stop)
        return bash.start()

    def calls(self):
        return (self.root / "calls").read_text(encoding="utf-8").splitlines()

    def test_linked_products_build_one_host_bridge_before_swift(self):
        self.swift_product("First", {"executable": None}, "TelegramRust")
        self.swift_product("Second", {"library": ["dynamic"]}, "Loom")
        bash = self.bridge()
        for names in [("First", "Second"), ("Second", "First")]:
            code, output = self.run_tool(*names)
            self.assertEqual(code, 0)
            self.assertIn("2 of 2 packages build whole.", output)
            self.assertEqual([line.split()[0] for line in self.calls()], ["bridge", "build", "build"])
            (self.root / "calls").unlink()
        self.assertEqual(bash.call_count, 2)

    @unittest.skipUnless(sys.platform == "linux", "the Linux bridge prefix")
    def test_bridge_uses_requested_prefix_without_host_bash(self):
        bash = shutil.which("bash")
        env = shutil.which("env")
        if not bash or not env:
            self.skipTest("requires Bash and env")
        manifest = self.root / "packages/Loom/rust/bridge/Cargo.toml"
        manifest.parent.mkdir(parents=True)
        manifest.touch()
        script = self.root / "rust/app/build.sh"
        script.parent.mkdir(parents=True)
        script.write_text('[ "$BRIDGE_PREFIX_TEST" = selected ]\n')
        toolchain = self.root / "toolchain"
        toolchain.mkdir()
        (toolchain / "bash").symlink_to(bash)
        tool.os.environ["PATH"] = str(self.root / "empty-path")
        self.assertTrue(tool.prepare_bridge([env, f"PATH={toolchain}", "BRIDGE_PREFIX_TEST=selected"]))
        with contextlib.redirect_stderr(io.StringIO()) as errors:
            self.assertFalse(tool.prepare_bridge([]))
        self.assertIn(tool.missing_bash(), errors.getvalue())

    def test_libraries_and_foreign_paths_need_no_host_bridge(self):
        self.swift_product("First", {"library": ["automatic"]}, "TelegramRust")
        self.swift_product("Second", {"executable": None}, self.root / "external/TelegramRust")
        with mock.patch.object(tool, "bridge_bash", side_effect=AssertionError):
            self.assertEqual(self.run_tool()[0], 0)
            self.assertEqual([line.split()[0] for line in self.calls()], ["build", "build"])

    def manifest_package(self, name, targets, products=(), depends=()):
        package = self.root / "packages" / name
        package.mkdir(exist_ok=True)
        (package / "Package.swift").touch()
        dependencies = []
        for item in depends:
            alias, path = item if isinstance(item, tuple) else (Path(item).name, item)
            path = path if isinstance(path, Path) else self.root / "packages" / path
            dependencies.append({"fileSystem": [{"identity": path.name.lower(), "nameForTargetDependencyResolutionOnly": alias, "path": str(path)}]})
        self.write_manifest(name, {"targets": targets, "dependencies": dependencies,
                                   "products": [{"name": item, "targets": [item]} for item in products]})

    def target(self, name, *dependencies, kind="regular", **extra):
        return {"name": name, "type": kind, "dependencies": list(dependencies), **extra}

    def product(self, name, package="Loom", platforms=None):
        return {"product": [name, package, None, {"platformNames": platforms} if platforms else None]}

    def by_name(self, name):
        return {"byName": [name, None]}

    def loom_package(self):
        link = [{"tool": "linker", "kind": {"linkedLibrary": {"_0": "loom_bridge"}}}]
        self.manifest_package("Loom", [
            self.target("CLoomBridge"),
            self.target("LoomBridge", self.by_name("CLoomBridge")),
            self.target("LoomCore", self.by_name("LoomBridge")),
            self.target("LoomRustLibrary", kind="plugin"),
            self.target("loom-plans", self.by_name("CLoomBridge"), self.by_name("LoomBridge"), kind="executable",
                        settings=link, pluginUsages=[{"plugin": ["LoomRustLibrary", None]}]),
            self.target("LoomPlans", self.by_name("loom-plans"), kind="plugin"),
            self.target("LoomLayoutPlans", self.by_name("LoomCore"), pluginUsages=[{"plugin": ["LoomPlans", None]}]),
            self.target("LoomUI", self.by_name("LoomCore"), self.by_name("LoomLayoutPlans")),
        ], ["LoomCore", "LoomUI"])

    def library(self, name, targets, *dependencies):
        self.manifest_package(name, targets, [name], dependencies)
        package = self.root / "packages" / name
        (package / "describe.json").write_text(json.dumps({"products": [{"name": name, "type": {"library": ["automatic"]}}]}))

    def assert_prepared(self, *names):
        self.record(*names)
        code, output = self.run_tool()
        self.assertEqual(code, 0, output)
        self.assertEqual([line.split()[0] for line in self.calls()], ["bridge", *["build"] * len(names)])

    def assert_unprepared(self, name):
        self.record(name)
        with mock.patch.object(tool, "bridge_bash", side_effect=AssertionError):
            code, output = self.run_tool()
        self.assertEqual(code, 0, output)
        self.assertNotIn("Could not inspect", output)
        self.assertEqual([line.split()[0] for line in self.calls()], ["build"])

    def neural_views(self, loom="Loom"):
        self.loom_package()
        self.manifest_package("TelegramRust", [self.target("TelegramRust")], ["TelegramRust"])
        self.manifest_package("PlatformServices", [self.target("PlatformServices")], ["PlatformServices"])
        views = [self.by_name("NeuralActivityMotion"), self.product("LoomCore"), self.product("LoomUI"), self.product("PlatformServices", "PlatformServices")]
        self.library("NeuralActivityViews", [
            self.target("NeuralActivityMotion", self.product("TelegramRust", "TelegramRust")),
            self.target("NeuralActivityViews", *views),
            self.target("NeuralActivityViewsTests", self.by_name("NeuralActivityViews"), kind="test"),
        ], "TelegramRust", loom, "PlatformServices")

    def test_an_automatic_library_prepares_the_bridge_for_a_build_tool(self):
        self.neural_views()
        self.bridge()
        self.assert_prepared("NeuralActivityViews")

    def test_two_libraries_that_use_loom_ui_prepare_the_bridge_once(self):
        self.neural_views()
        self.library("LoomWidgets", [self.target("LoomWidgets", self.product("LoomCore"), self.product("LoomUI"))], "Loom")
        self.bridge()
        self.assert_prepared("LoomWidgets", "NeuralActivityViews")

    def test_failed_tool_bridge_is_not_retried_and_unrelated_libraries_still_build(self):
        self.neural_views()
        self.library("LoomWidgets", [self.target("LoomWidgets", self.product("LoomUI"))], "Loom")
        self.library("Strings", [self.target("Strings", self.product("LoomCore"))], "Loom")
        self.bridge(exit_code=1)
        code, output = self.run_tool("LoomWidgets", "NeuralActivityViews", "Strings")
        self.assertEqual(code, 1, output)
        self.assertIn("Failed: LoomWidgets, NeuralActivityViews.", output)
        self.assertEqual([line.split()[0] for line in self.calls()], ["bridge", "build"])
        dumps = (self.root / "dumps").read_text(encoding="utf-8").splitlines()
        self.assertEqual(dumps.count(f"dump {self.root / 'packages' / 'Loom'}"), 1)

    def test_a_build_tool_behind_another_local_package_is_found(self):
        self.loom_package()
        self.manifest_package("Middle", [self.target("Middle", self.product("LoomUI"))], ["Middle"], ["Loom"])
        self.library("First", [self.target("First", self.product("Middle", "Alias"))], ("Alias", "Middle"))
        self.bridge()
        self.assert_prepared("First")

    def test_loom_core_alone_needs_no_bridge(self):
        self.loom_package()
        self.library("Strings", [
            self.target("Strings"),
            self.target("Colors", self.by_name("Strings"), self.product("LoomCore", platforms=["linux", "windows", "android"])),
        ], "Loom")
        self.assert_unprepared("Strings")

    def test_loom_ui_of_another_path_needs_no_bridge(self):
        self.neural_views(loom=self.root / "external/Loom")
        self.assert_unprepared("NeuralActivityViews")

    def test_loom_ui_of_tests_or_another_system_needs_no_bridge(self):
        self.loom_package()
        self.library("First", [
            self.target("First", self.product("LoomCore"), self.product("LoomUI", platforms=["macos"])),
            self.target("FirstTests", self.by_name("First"), self.product("LoomUI"), kind="test"),
        ], "Loom")
        self.assert_unprepared("First")

    def test_missing_loom_fails_only_the_linked_package(self):
        self.swift_product("First", {"executable": None}, "TelegramRust")
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            code, output = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn("git submodule update --init -- packages/Loom", errors.getvalue())
        self.assertIn("Failed: First.", output)
        self.assertEqual(len(self.calls()), 1)
        self.assertIn(str(self.root / "packages/Second"), self.calls()[0])

    def test_failed_or_missing_native_bash_never_counts_a_stale_archive(self):
        self.swift_product("First", {"executable": None}, "TelegramRust")
        self.swift_product("Second", {"executable": None}, "Loom")
        self.swift_product("Independent", {"library": ["static"]}, "TelegramRust")
        bash = self.bridge(exit_code=1)
        archive = self.root / "rust/app/build" / ("loom_bridge.lib" if sys.platform == "win32" else "libloom_bridge.a")
        archive.parent.mkdir()
        archive.touch()
        for shell in [sys.executable, None]:
            bash.return_value = shell
            errors = io.StringIO()
            with contextlib.redirect_stderr(errors):
                code, output = self.run_tool("First", "Second", "Independent")
            self.assertEqual(code, 1)
            self.assertIn("Failed: First, Second.", output)
            self.assertIn("1 of 3 packages build whole.", output)
            self.assertEqual([line.split()[0] for line in self.calls()], ["bridge", "build"] if shell else ["build"])
            if not shell:
                self.assertIn(tool.missing_bash(), errors.getvalue())
            (self.root / "calls").unlink()
        self.assertEqual(bash.call_count, 2)

    def test_staged_engine_uses_its_bridge_unless_standalone_is_selected(self):
        self.swift_product("First", {"executable": None}, "TelegramRust")
        self.record(engine=["First"])
        self.bridge()
        tool.os.environ["TELEGRAM_ENGINE"] = "/engine"
        self.bridge_link(present=False)
        self.assertEqual(self.run_tool()[0], 0)
        self.assertEqual([line.split()[0] for line in self.calls()], ["build"])
        (self.root / "calls").unlink()
        self.bridge_link(present=True)
        self.assertEqual(self.run_tool()[0], 0)
        self.assertEqual([line.split()[0] for line in self.calls()], ["bridge", "build"])

    def test_unavailable_graph_preserves_the_actual_build_result(self):
        self.swift_product("Broken", {"executable": None}, "TelegramRust")
        graph = self.root / "packages/Broken/graph.json"
        for data in [b"not JSON", b'{"path": 0}']:
            graph.write_bytes(data)
            code, output = self.run_tool("Broken", "First")
            self.assertEqual(code, 1)
            self.assertIn("Could not inspect", output)
            self.assertIn("Failed: Broken.", output)
            self.assertEqual([line.split()[0] for line in self.calls()], ["build", "build"])
            (self.root / "calls").unlink()

    def test_a_failure_doesnt_hide_the_packages_after_it(self):
        self.record("Broken", "First")
        code, output = self.run_tool()
        self.assertEqual(code, 1)
        self.assertRegex(output, r"\| Broken \| \d+ \| failed \|\n\| First \| \d+ \| built \|")
        self.assertIn("Failed: Broken.", output)

    def test_only_a_crash_of_the_toolchain_is_tried_again(self):
        self.record("Crashing", "Broken")
        code, output = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn("crashed with exit code 139; building Crashing once more", output)
        self.assertIn("Failed: Broken.", output)
        self.assertEqual(len((self.root / "calls").read_text(encoding="utf-8").splitlines()), 3)

    @unittest.skipUnless(sys.platform == "linux", "a Linux toolchain wrapper")
    def test_a_toolchain_that_disappears_during_build_is_reported_without_a_traceback(self):
        self.record("First")
        self.swift.write_text(
            '#!/bin/sh\n'
            '[ "$1" = swift ] && shift\n'
            'if [ "$1" = --version ]; then rm "$0"; echo "Swift version 1"; exit 0; fi\n'
        )
        self.swift.chmod(0o755)
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            code, output = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn("Failed: First.", output)
        self.assertIn("cannot run", errors.getvalue())

    def test_a_named_package_can_be_tried_before_it_is_listed(self):
        self.assertEqual(self.run_tool("Broken")[0], 1)
        with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
            self.run_tool("Missing")

    def test_reduced_engine_packages_do_not_count_as_whole(self):
        shutil.copyfile(TOOLS.parent / tool.LIST, self.root / tool.LIST)
        packages = {
            "ChatModeTypes": (["PreviewRanges"], ["MessageTypes", "ChatPermissions"]),
            "InstantPageUI": (["InstantPageState"], ["InstantPageDocument"]),
            "PeerModerationUI": (["ModerationRules"], []),
            "PollResultsUI": (["PollDraftRules"], []),
            "RichTextEditorViews": (["EditorButtonLayout", "EditorButtonColors", "EditorTextGeometry"], []),
        }
        for name in packages:
            package = self.root / "packages" / name
            package.mkdir()
            (package / "Package.swift").touch()
        for whole in (False, True):
            for name, (rules, extra) in packages.items():
                modules = rules + ([name, *extra] if whole else [])
                targets = [{"name": module + suffix} for module in modules for suffix in ("", "Tests")]
                self.write_manifest(name, {"targets": targets})
            code, output = self.run_tool(*packages)
            self.assertEqual(code, 0)
            self.assertIn(f"{5 if whole else 0} of 5 packages build whole.", output)
            for name in packages:
                self.assertEqual(f"SKIPPED in {name}:" in output, not whole)

    def test_reduced_engine_products_are_checked_in_the_prefix(self):
        shutil.copyfile(TOOLS.parent / tool.LIST, self.root / tool.LIST)
        names = ["ChatListUI", "HTMLBubbles", "ImageCanvasUI", "LottiePlayer", "GroupCallScreenUI", "CallVideoLayer"]
        summary = self.root / "summary.md"
        tool.os.environ["GITHUB_STEP_SUMMARY"] = str(summary)
        for full in (False, True):
            summary.write_text("")
            for name in names:
                package = self.root / "packages" / name
                package.mkdir(exist_ok=True)
                (package / "Package.swift").touch()
                products = [{"name": name if full else "Rules", "type": {"library": ["automatic"]}}]
                (package / "describe.json").write_text(json.dumps({"products": products, "targets": [{"name": name}]}))
            code, output = self.run_tool(*names)
            self.assertEqual(code, 0)
            for report in (output, summary.read_text(encoding="utf-8")):
                self.assertIn(f"{len(names) if full else 0} of {len(names)} packages build whole.", report)
                for name in names:
                    result = "built" if full else "built in part, the rest SKIPPED"
                    self.assertRegex(report, rf"\| {name} \| \d+ \| {result} \|")
            self.assertEqual(["--disable-build-manifest-caching" in line for line in self.calls()],
                             [False, False, False, False, True, True])
            (self.root / "calls").unlink()

    def test_required_products_after_the_bridge_is_ready(self):
        self.record("First", engine=["Second", "Crashing", "Broken"])
        path = self.root / tool.LIST
        listed = json.loads(path.read_text())
        listed["requiredProducts"] = {"Second": "Product", "Crashing": "Missing", "Broken": "Missing"}
        path.write_text(json.dumps(listed))
        self.swift_product("First", {"executable": None}, "Loom")
        self.swift_product("Second", {"library": ["automatic"]}, "Loom")
        (self.root / "packages/Crashing/describe.json").write_text("not JSON")
        self.bridge()
        tool.os.environ["TELEGRAM_ENGINE"] = "/engine"
        code, output = self.run_tool()
        self.assertEqual(code, 1)
        self.assertIn("2 of 4 packages build whole.", output)
        self.assertIn("SKIPPED in Crashing:", output)
        self.assertIn("Failed: Broken.", output)
        self.assertNotIn("SKIPPED in Second:", output)

    def test_named_helpers_require_each_service_and_its_tests(self):
        shutil.copyfile(TOOLS.parent / tool.LIST, self.root / tool.LIST)
        captions = ["TinyASR", "LiveCaptionsCore", "LiveCaptionsServer", "LiveCaptionsServiceRunner", "LiveCaptionsCoreTests"]
        calls = ["CCallMedia", "CallMediaServer", "CallAudioService", "CallVideoService"]
        parts = ["CCallParts", "CallPartsServer", "CallPartsService", "CallPartsProcessTests"]
        images = ["LoomMediaNative", "ImageDecodeService", "ImageDecodeProcessTests"]
        tiles = ["ImageDecodeHEIFNative", "ImageDecodeHEIFTiles", "ImageDecodeHEIFTilesTests"]

        def check(name, targets, whole=False):
            with self.subTest(platform=tool.PLATFORM, package=name, targets=targets):
                self.write_manifest(name, {"targets": [{"name": target} for target in targets]})
                code, output = self.run_tool(name)
                self.assertEqual(code, 0)
                self.assertIn("1 of 1 packages build whole." if whole else "0 of 1 packages build whole.", output)
                self.assertEqual(f"SKIPPED in {name}:" in output, not whole)
                self.assertEqual("built in part, the rest SKIPPED" in output, not whole)

        for name in ("LiveCaptions", "CallsMediaIsolation", "ImageDecodeXPC"):
            folder = self.root / "packages" / name
            folder.mkdir()
            (folder / "Package.swift").touch()
        for system in ("linux", "windows"):
            with mock.patch.object(tool, "PLATFORM", system):
                check("LiveCaptions", ["LiveCaptions", "CaptionResamplerTests"])
                check("LiveCaptions", ["LiveCaptions", *captions[:-1]])
                check("LiveCaptions", ["LiveCaptions", *captions], whole=True)
                for name, client, first, second in (
                    ("CallsMediaIsolation", ["CallParts"], calls, parts),
                    ("ImageDecodeXPC", ["ImageDecodeXPC", "ImageDecodeHEIF", "ImageDecodeHEIFTests"], images, tiles),
                ):
                    check(name, client)
                    check(name, client + first)
                    check(name, client + second)
                    complete = client + first + second
                    for missing in (first[-1], second[-1]):
                        check(name, [target for target in complete if target != missing])
                    check(name, complete, whole=True)

    def test_named_telegram_xpc_requires_the_widget_client_and_its_tests(self):
        listed = json.loads((TOOLS.parent / tool.LIST).read_text(encoding="utf-8"))
        (self.root / tool.LIST).write_text(json.dumps(listed))
        package = self.root / "packages" / "TelegramXPC"
        package.mkdir()
        (package / "Package.swift").touch()
        targets = []
        for name in ("WidgetEngineXPC", "WidgetEngineXPCTests"):
            self.write_manifest("TelegramXPC", {"targets": targets})
            code, output = self.run_tool("TelegramXPC")
            self.assertEqual(code, 0)
            self.assertIn("SKIPPED in TelegramXPC:", output)
            self.assertIn("0 of 1 packages build whole.", output)
            targets.append({"name": name})
        self.write_manifest("TelegramXPC", {"targets": targets})
        code, output = self.run_tool("TelegramXPC")
        self.assertEqual(code, 0)
        self.assertIn("1 of 1 packages build whole.", output)
        self.assertNotIn("- TelegramXPC:", output)

    def test_the_list_only_grows(self):
        (self.root / tool.LIST).unlink()
        self.git("init", "-q")
        self.git("commit", "-q", "--allow-empty", "-m", "before the list")
        self.record("First", engine=["Second"])
        self.assertEqual(self.run_tool("--base", "HEAD")[0], 0)
        self.git("add", tool.LIST)
        self.git("commit", "-q", "-m", "list")
        self.record("First", "Second", "Broken")
        self.assertEqual(tool.removed(tool.recorded("HEAD"), ["First", "Second", "Broken"]), [])
        self.record("First")
        code, output = self.run_tool("--base", "HEAD")
        self.assertEqual(code, 1)
        self.assertIn("lost Second", output)
        (self.root / "packages/Second/Package.swift").unlink()
        self.assertEqual(self.run_tool("--base", "HEAD")[0], 0)
        with self.assertRaisesRegex(SystemExit, "not a commit"):
            self.run_tool("--base", "missing")


class ListTests(unittest.TestCase):
    def test_listed_packages_exist_and_ci_runs_for_each(self):
        listed = json.loads((tool.ROOT / tool.LIST).read_text(encoding="utf-8"))
        names = listed["packages"]
        self.assertGreaterEqual(len(names), 15)
        self.assertEqual(names, sorted(set(names), key=str.lower))
        self.assertEqual(listed["engine"], sorted(listed["engine"], key=str.lower))
        for name, product in listed["requiredProducts"].items():
            self.assertIn(name, listed["engine"])
            self.assertIsInstance(product, str)
            self.assertTrue(product.strip(), name)
        self.assertLessEqual(set(listed["refreshManifest"]), set(listed["requiredProducts"]))
        self.assertLessEqual(set(listed["only"]), set(tool.whole(listed)))
        self.assertLessEqual(set(listed["only"].values()), {"linux", "windows"})
        every = [*tool.whole(listed), *listed["blocked"]]
        self.assertEqual(len(every), len(set(every)))
        for name in every:
            self.assertTrue((tool.ROOT / "packages" / name / "Package.swift").is_file(), name)
        for name, part in listed.get("partial", {}).items():
            self.assertTrue((tool.ROOT / "packages" / name / "Package.swift").is_file(), name)
            self.assertIsInstance(part.get("skips"), str)
            self.assertTrue(part["skips"].strip(), name)
            has_targets = "targets" in part
            has_needs = "needs" in part
            if has_targets:
                targets = part["targets"]
                self.assertIsInstance(targets, list, name)
                self.assertTrue(targets and all(isinstance(t, str) and t.strip() for t in targets), name)
            if has_needs:
                needs = part["needs"]
                self.assertIsInstance(needs, str, name)
                self.assertTrue(needs.strip(), name)
            self.assertTrue(has_targets or has_needs, name)
        for workflow_path in [".github/workflows/isolated-parsers-linux.yml", ".github/workflows/isolated-parsers-windows.yml"]:
            workflow = (tool.ROOT / workflow_path).read_text(encoding="utf-8")
            if re.search(r"^\s+pull_request:", workflow, re.M):
                self.assertEqual(set(names) - set(re.findall(r"- 'packages/([^/*]+)/\*\*'", workflow)), set(), workflow_path)
                for path in ["tools/test-linux-packages", tool.LIST]:
                    self.assertIn(f"- '{path}'\n", workflow, workflow_path)
            else:
                self.assertRegex(workflow, re.compile(r"^\s+workflow_dispatch:", re.M), workflow_path)


if __name__ == "__main__":
    unittest.main()
