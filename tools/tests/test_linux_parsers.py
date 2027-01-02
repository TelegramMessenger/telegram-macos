import importlib.machinery
import importlib.util
import io
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack
import unittest
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
loader = importlib.machinery.SourceFileLoader("test_linux_parsers_tool", str(TOOLS / "test-linux-parsers"))
spec = importlib.util.spec_from_loader(loader.name, loader)
tool = importlib.util.module_from_spec(spec)
loader.exec_module(tool)

MAC = {"platformNames": ["macos"]}
WINDOWS = {"platformNames": ["windows"]}


def target(name, *dependencies, kind="regular"):
    return {"name": name, "type": kind, "dependencies": list(dependencies)}


class NativePreflightTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux-only parser runner")
    def test_empty_shard_completes_without_toolchain(self):
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch)
            summary = folder / "summary.md"
            environment = dict(os.environ, PATH=scratch, GITHUB_STEP_SUMMARY=str(summary))
            command = [sys.executable, "-B", str(TOOLS / "test-linux-parsers"), "VideoThumbnailTimingTests",
                       "--shard", "2", "--shards", "2"]
            result = subprocess.run(command, env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stderr, "")
            self.assertIn("No parser suites assigned to shard 2 of 2.", result.stdout)
            self.assertEqual(summary.read_text(encoding="utf-8"), result.stdout)

    @unittest.skipUnless(sys.platform.startswith("linux") and shutil.which("swift"), "needs native Swift on Linux")
    def test_missing_compilers_are_reported_without_traceback(self):
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch)
            environment = dict(os.environ, PATH=str(folder))
            command = [sys.executable, "-B", str(TOOLS / "test-linux-parsers"), "BoundedMemoryTests"]
            for missing in ("swift", "clang"):
                if missing == "clang":
                    (folder / "swift").symlink_to(shutil.which("swift"))
                result = subprocess.run(command, env=environment, capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)
                self.assertIn(f"cannot run {missing} --version", result.stderr)
                self.assertNotIn("Traceback", result.stderr)


class NativeBashTests(unittest.TestCase):
    def test_prefix_quoting_keeps_native_windows_paths_and_posix_escapes(self):
        with mock.patch.object(sys, "platform", "win32"):
            self.assertEqual(tool.split_prefix(r'"C:\Program Files\wrapper.exe" C:\project\one --flag'),
                             [r"C:\Program Files\wrapper.exe", r"C:\project\one", "--flag"])
        with mock.patch.object(sys, "platform", "linux"):
            self.assertEqual(tool.split_prefix(r'/usr/bin/wrapper path\ with\ spaces "quoted path"'),
                             ["/usr/bin/wrapper", "path with spaces", "quoted path"])

    def test_windows_parser_build_uses_git_bash_instead_of_wsl(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            wsl = root / "Windows/System32/bash.exe"
            git = root / "Git/cmd/git.exe"
            native = root / "Git/bin/bash.exe"
            native.parent.mkdir(parents=True)
            native.touch()
            with mock.patch.object(sys, "platform", "win32"), mock.patch.dict(os.environ, PATH=str(wsl.parent)), \
                    mock.patch.object(tool.shutil, "which", side_effect=lambda name: str(wsl if name == "bash" else git)), \
                    mock.patch.object(tool.subprocess, "run") as run:
                tool.build_rust_library("rust/app")
            run.assert_called_once_with([str(native), str(tool.ROOT / "rust/app/build.sh")], check=True)

    def test_windows_parser_build_refuses_wsl_when_no_native_bash(self):
        with tempfile.TemporaryDirectory() as folder:
            wsl = Path(folder) / "WindowsApps/bash.exe"
            with mock.patch.object(sys, "platform", "win32"), mock.patch.dict(os.environ, PATH=str(wsl.parent)), \
                    mock.patch.object(tool.shutil, "which", side_effect=lambda name: str(wsl) if name == "bash" else None), \
                    mock.patch.object(tool.subprocess, "run") as run:
                with self.assertRaisesRegex(SystemExit, "native Git Bash or MSYS2 Bash"):
                    tool.build_rust_library("rust/app")
            run.assert_not_called()


class ClosureTests(unittest.TestCase):
    def test_follows_dependencies_of_the_platform_only(self):
        manifest = {"name": "Demo", "targets": [
            target("CoreTests", {"byName": ["Core", None]}, {"target": ["Server", MAC]}, kind="test"),
            target("Core", {"product": ["Payload", "Loom", None, None]}, {"product": ["Transport", "Loom", None, MAC]}, {"byName": ["Native", None]}, {"target": ["Pipe", WINDOWS]}),
            target("Native"), target("Pipe"), target("Server", {"product": ["Mac", "MacPackage", None, None]}),
        ]}
        self.assertEqual(tool.closure(manifest, "CoreTests", "linux"), (["Core", "CoreTests", "Native"], ["Payload"], ["Loom"]))
        self.assertEqual(tool.closure(manifest, "CoreTests", "windows"), (["Core", "CoreTests", "Native", "Pipe"], ["Payload"], ["Loom"]))
        for suite in ["Core", "Missing"]:
            with self.assertRaisesRegex(tool.ManifestError, "not a test target of Demo"):
                tool.closure(manifest, suite, "linux")

    def test_follows_build_tool_plugins(self):
        core = target("Core")
        core["pluginUsages"] = [{"plugin": ["Plugin", None]}]
        manifest = {"name": "Demo", "targets": [
            target("CoreTests", {"byName": ["Core", None]}, kind="test"), core,
            target("Plugin", {"byName": ["Tool", None]}, kind="plugin"), target("Tool"),
        ]}
        self.assertEqual(tool.closure(manifest, "CoreTests", "linux"), (["Core", "CoreTests", "Plugin", "Tool"], [], []))

    def test_webp_manifest_keeps_only_c_sources_except_utils(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for path in ["src/dec/vp8.c", "src/utils/utils.c", "src/utils/other.c", "src/demux/demux.c",
                         "src/demux/Makefile.in", "sharpyuv/color.c", "sharpyuv/libsharpyuv.rc"]:
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).touch()
            text = tool.webp_manifest(root)
            self.assertIn('library("webp", ["src/dec/vp8.c", "src/utils/other.c"])', text)
            self.assertIn('library("webpdemux", ["src/demux/demux.c"])', text)
            self.assertIn('library("sharpyuv", ["sharpyuv/color.c"])', text)

    def test_windows_webp_libraries_accept_both_archive_names(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "libwebp.a").write_bytes(b"webp")
            (root / "libsharpyuv.a").write_bytes(b"sharp")
            (root / "webpdemux.lib").write_bytes(b"demux")
            tool.windows_webp_libraries(root)
            self.assertEqual((root / "webp.lib").read_bytes(), b"webp")
            self.assertEqual((root / "sharpyuv.lib").read_bytes(), b"sharp")
            self.assertEqual((root / "webpdemux.lib").read_bytes(), b"demux")

    def test_manifest_keeps_the_original_text(self):
        text = tool.portable_manifest("let package = 1\n", ["A"], [], ["Loom"])
        self.assertTrue(text.startswith("let package = 1\n"))
        self.assertIn('let portableTargets: Set<String> = ["A"]', text)

    def test_manifest_preserves_unicode_names_in_swift_strings(self):
        text = tool.portable_manifest("", ["Prüfung"], ["画像"], ["Данные"])
        self.assertIn('let portableTargets: Set<String> = ["Prüfung"]', text)
        self.assertIn('let portableProducts: Set<String> = ["画像"]', text)
        self.assertIn('let portablePackages: Set<String> = ["Данные"]', text)

    def test_dependency_keeps_only_the_wanted_products_and_their_targets(self):
        manifest = {"name": "Demo", "products": [{"name": "Client", "targets": ["Client"]}, {"name": "Server", "targets": ["Server"]}], "targets": [
            target("Client", {"byName": ["Contract", None]}), target("Contract", {"product": ["Loom", "Loom", None, None]}),
            target("Server", {"product": ["Mac", "MacPackage", None, None]}), target("ClientTests", {"byName": ["Client", None]}, kind="test"),
        ]}
        text = tool.portable_dependency("let package = 1", manifest, ["Client", "Unrelated"], "linux")
        self.assertIn('Set<String>(["Client"]).contains', text)
        self.assertIn('let portableTargets: Set<String> = ["Client", "Contract"]', text)
        self.assertIn('let portablePackages: Set<String> = ["Loom"]', text)
        self.assertTrue(text.endswith("package.products = offeredProducts\n}\n"))

    @unittest.skipUnless(shutil.which("swift"), "needs swift")
    def test_filter_locals_do_not_collide_with_package_declarations(self):
        source = """// swift-tools-version:5.6
import PackageDescription
let portableTargets: [Target] = [.target(name: "Core"), .target(name: "Other")]
let portablePackages: [Package.Dependency] = []
let portableProducts: [Product] = [.library(name: "Kit", targets: ["Core"])]
let offeredProducts = portableProducts + [.library(name: "Other", targets: ["Other"])]
let package = Package(name: "Demo", products: offeredProducts, dependencies: portablePackages, targets: portableTargets)
"""
        with tempfile.TemporaryDirectory() as folder:
            def describe(text):
                Path(folder, "Package.swift").write_text(text, encoding="utf-8")
                return json.loads(subprocess.check_output(["swift", "package", "--package-path", folder, "dump-package"]))

            manifest = describe(source)
            for name, text, products in [
                ("suite", tool.portable_manifest(source, ["Core"], [], []), []),
                ("dependency", tool.portable_dependency(source, manifest, ["Kit"], "linux"), ["Kit"]),
            ]:
                with self.subTest(name):
                    filtered = describe(text)
                    self.assertEqual([target["name"] for target in filtered["targets"]], ["Core"])
                    self.assertEqual([product["name"] for product in filtered["products"]], products)

    @unittest.skipUnless(shutil.which("swift"), "needs swift")
    def test_manifest_keeps_the_programs_of_its_targets(self):
        source = """// swift-tools-version:5.6
import PackageDescription
let package = Package(name: "Demo", products: [
    .library(name: "Client", targets: ["Client"]),
    .executable(name: "Service", targets: ["ServiceRunner"]),
    .executable(name: "Other", targets: ["OtherRunner"]),
    .executable(name: "Both", targets: ["ServiceRunner", "OtherRunner"]),
], targets: [.target(name: "Client"), .executableTarget(name: "ServiceRunner"), .executableTarget(name: "OtherRunner")])
"""
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "Package.swift").write_text(tool.portable_manifest(source, ["Client", "ServiceRunner"], [], []), encoding="utf-8")
            manifest = json.loads(subprocess.check_output(["swift", "package", "--package-path", folder, "dump-package"]))
        self.assertEqual([(product["name"], product["targets"]) for product in manifest["products"]], [("Service", ["ServiceRunner"])])
        self.assertEqual({target["name"] for target in manifest["targets"]}, {"Client", "ServiceRunner"})

    def test_manifest_can_read_dependency_kinds(self):
        for version, expected in [("5.5", "5.6"), ("5.6", "5.6"), ("5.9", "5.9"), ("5.10", "5.10")]:
            text = tool.portable_manifest(f"// swift-tools-version:{version}\n", [], [], [])
            self.assertTrue(text.startswith(f"// swift-tools-version:{expected}\n"), version)


class ReportTests(unittest.TestCase):
    def test_counts_only_executed_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder, "report.xml")
            self.assertEqual(tool.executed(report), 0)
            report.write_text("<testsuites><testsuite/></testsuites>")
            self.assertEqual(tool.executed(report), 0)
            report.write_text('<testsuites><testsuite><testcase name="a"/><testcase name="b"><skipped/></testcase></testsuite></testsuites>')
            self.assertEqual(tool.executed(report), 1)

    def test_all_runtime_skips_leave_no_executed_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder, "report.xml")
            report.write_text('<testsuite><testcase classname="AppTests.Host" name="testWindow"/></testsuite>')
            for name in ("Host.testWindow", "-[AppTests.Host testWindow]"):
                output = [f"Test Case '{name}' skipped (0.001 seconds).".encode()]
                self.assertEqual(tool.executed(report, output), 0)

    def test_runtime_skips_match_the_xctest_class_and_method_once(self):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder, "report.xml")
            report.write_text('<testsuite><testcase classname="AppTests.Host" name="testOpen"/>'
                              '<testcase classname="AppTests.Store" name="testOpen"/>'
                              '<testcase classname="AppTests.Host" name="testRead"><skipped/></testcase></testsuite>')
            report.with_name("report-swift-testing.xml").write_text('<testsuite><testcase name="testOpen()"/></testsuite>')
            skipped = b"Test Case 'Host.testOpen' skipped (0.1 seconds)."
            output = [skipped, skipped, b"Test Case 'Host.testRead' skipped (0.1 seconds).",
                      b"Test Case 'Store.testOpen' passed (0.1 seconds).", b"skipped Store.testOpen"]
            self.assertEqual(tool.executed(report, output), 2)

    def test_counts_swift_testing_with_or_without_xctest(self):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder, "WidgetEngineCoreTests.xml")
            swift = Path(folder, "WidgetEngineCoreTests-swift-testing.xml")
            swift.write_text('<testsuite><testcase name="first()"/><testcase name="second()"><skipped/></testcase></testsuite>')
            self.assertEqual(tool.executed(report), 1)
            report.write_text('<testsuite><testcase name="testThird"/></testsuite>')
            self.assertEqual(tool.executed(report), 2)


class SuiteTests(unittest.TestCase):
    def test_run_only_removes_its_own_package_copies(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            package = root / "packages/Demo"
            package.mkdir(parents=True)
            (package / "Package.swift").write_text('.package(path: "../LoomTelegramAPI")')
            api = root / "packages/LoomTelegramAPI"
            api.mkdir()
            (api / "Package.swift").write_text("let package = 2")
            sibling = package.with_name(f"Demo.{tool.PLATFORM}")
            other = api.with_name(f"LoomTelegramAPI.{tool.PLATFORM}")
            other.mkdir()
            marker = other / "keep"
            marker.write_text("original")
            entry = {"package": "Demo", "suite": "DemoTests"}
            manifest = b'{"targets":[{"name":"DemoTests","type":"test","dependencies":[]}]}'
            with mock.patch.multiple(tool, ROOT=root, APP_DATA=api), mock.patch.object(tool.subprocess, "run") as run:
                run.return_value.stdout = manifest
                run.return_value.returncode = 1
                self.assertEqual(tool.run(entry, root, [])[2], "failed")
                self.assertEqual(marker.read_text(), "original")
                self.assertFalse(sibling.exists())
                with self.assertRaisesRegex(SystemExit, "already exists"):
                    tool.run(dict(entry, app_data=True), root, [])
                self.assertFalse(sibling.exists())
                self.assertEqual(marker.read_text(), "original")
                sibling.mkdir()
                with self.assertRaisesRegex(SystemExit, "already exists"):
                    tool.run(entry, root, [])
                self.assertTrue(sibling.exists())
                sibling.rmdir()
                marker.unlink()
                other.rmdir()
                run.side_effect = [run.return_value, RuntimeError("generation failed")]
                with self.assertRaisesRegex(RuntimeError, "generation failed"):
                    tool.run(dict(entry, app_data=True), root, [])
                self.assertFalse(sibling.exists())
                self.assertFalse(other.exists())

    def test_windows_uses_the_built_bridge_and_keeps_other_environment_settings(self):
        with tempfile.TemporaryDirectory(prefix="source tree ") as folder:
            root = Path(folder).resolve()
            package = root / "packages/Demo"
            package.mkdir(parents=True)
            (package / "Package.swift").write_text("let package = 1")
            prefix = ["container", "run"]
            for platform in ("linux", "windows"):
                for bridge in (False, True):
                    for widget in (False, True):
                        for override in (None, "caller library"):
                            entry = {"package": "Demo", "suite": "DemoTests", "rust_bridge": bridge}
                            manifest = {"name": "Demo", "targets": [
                                target("DemoTests", *([{"product": ["WidgetSandbox", "WidgetSandbox", None, None]}] if widget else []), kind="test"),
                            ]}
                            with self.subTest(platform=platform, bridge=bridge, widget=widget, override=override), \
                                    mock.patch.multiple(tool, ROOT=root, PLATFORM=platform), \
                                    mock.patch.dict(tool.os.environ, {"KEEP": "present", "WIDGET_SANDBOX_DEBUG_UNOPTIMIZED": "original"}), \
                                    mock.patch.object(tool, "described", return_value=manifest), mock.patch.object(tool.subprocess, "run") as run:
                                tool.os.environ.pop("LOOM_PORTABLE_WEBP", None)
                                tool.os.environ.pop("LOOM_RUST_LIBRARY", None)
                                if override is not None:
                                    tool.os.environ["LOOM_RUST_LIBRARY"] = override
                                expected = dict(tool.os.environ)
                                run.return_value.returncode = 1
                                self.assertEqual(tool.run(entry, root, prefix)[2], "failed")
                                self.assertEqual(run.call_args.args[0][:3], [*prefix, "swift"])
                                self.assertEqual(dict(tool.os.environ), expected)
                                if platform == "windows" and (bridge or widget):
                                    if bridge:
                                        expected.setdefault("LOOM_RUST_LIBRARY", str(root / "rust/app/build"))
                                    if widget:
                                        expected["WIDGET_SANDBOX_DEBUG_UNOPTIMIZED"] = "1"
                                    self.assertEqual(run.call_args.kwargs["env"], expected)
                                else:
                                    self.assertIsNone(run.call_args.kwargs["env"])

    def test_listed_suites_and_submodules_exist(self):
        modules = (tool.ROOT / ".gitmodules").read_text()
        for entry in tool.SUITES:
            with self.subTest(suite=entry["suite"]):
                manifest = Path("rust", entry["crate"], "Cargo.toml") if "crate" in entry else Path("packages", entry["package"], "Package.swift")
                self.assertIn(f'"{entry["suite"]}"', (tool.ROOT / manifest).read_text())
                for path in entry["submodules"]:
                    self.assertIn(f"path = {path}\n", modules)

    def test_a_crate_runs_with_cargo_and_needs_executed_tests(self):
        def result(passed, failed):
            return f"test result: {'FAILED' if failed else 'ok'}. {passed} passed; {failed} failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.00s\n"

        entry = {"crate": "demo", "suite": "telegram-demo"}
        cases = [(result(2, 0) + result(0, 0) + result(3, 0), 0, 5, "passed"), ("left: \u2192\n" + result(1, 2), 101, 3, "failed"),
                 (result(0, 0), 0, 0, "failed: no tests ran"), ("", 101, 0, "failed")]
        bash = tool.bridge_bash()
        with tempfile.TemporaryDirectory(prefix="crate tests ") as folder:
            root = Path(folder)
            cargo = root / "home/.cargo/bin/cargo"
            for path in (cargo.parent, root / "rust/demo", root / "core-xprojects"):
                path.mkdir(parents=True)
            (root / "core-xprojects/windows-msvc-path.sh").write_bytes(b"export LINKER=msvc\n")
            environment = {"PATH": str(root), "HOME": (root / "home").as_posix()}
            with mock.patch.object(tool, "ROOT", root), mock.patch.dict(os.environ, environment), mock.patch.object(tool, "bridge_bash", return_value=bash):
                for output, code, count, expected in cases:
                    cargo.write_bytes(f"""#!/bin/bash
[ "$LINKER ${{PWD##*/}} $*" = "msvc demo test --release --locked --offline" ] || exit 1
printf %s '{output}'
exit {code}
""".encode())
                    cargo.chmod(0o755)
                    console = io.TextIOWrapper(io.BytesIO(), encoding="cp1252")
                    with self.subTest(output=output, code=code), mock.patch.object(sys, "stdout", console):
                        self.assertEqual(tool.run(entry, root, ["container"]), (["demo"], count, expected))
                        self.assertEqual(console.buffer.getvalue(), output.encode())
                tool.bridge_bash.return_value = None
                self.assertEqual(tool.run(entry, root, []), (["demo"], 0, "failed: " + tool.missing_bash()))

    def test_suite_names_are_unique(self):
        self.assertEqual(len({entry["suite"] for entry in tool.SUITES}), len(tool.SUITES))

    def test_existing_copy_does_not_touch_reports_or_start_builds(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            package = root / "packages/Demo"
            package.mkdir(parents=True)
            (package / "Package.swift").touch()
            sibling = package.with_name(f"Demo.{tool.PLATFORM}")
            sibling.mkdir()
            marker = sibling / "keep"
            marker.write_bytes(b"original")
            report = root / "DemoTests.xml"
            for path in tool.reports(report):
                path.write_bytes(b"active report")
            entry = {"package": "Demo", "suite": "DemoTests", "webp": True, "loom_media": True}
            with mock.patch.object(tool, "ROOT", root), mock.patch.object(tool.subprocess, "run", side_effect=AssertionError("started a build")):
                with self.assertRaises(SystemExit) as stopped:
                    tool.run(entry, root, [])
            self.assertIn(str(sibling), str(stopped.exception))
            self.assertIn("move it aside", str(stopped.exception))
            self.assertEqual(marker.read_bytes(), b"original")
            for path in tool.reports(report):
                self.assertEqual(path.read_bytes(), b"active report")

    def test_the_copy_is_reserved_until_the_report_has_been_read(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            package = root / "packages/Demo"
            package.mkdir(parents=True)
            (package / "Package.swift").touch()
            sibling = package.with_name(f"Demo.{tool.PLATFORM}")
            entry = {"package": "Demo", "suite": "DemoTests"}
            manifest = b'{"targets":[{"name":"DemoTests","type":"test","dependencies":[]}]}'
            def count(_, output):
                self.assertTrue(sibling.is_dir())
                with ExitStack() as cleanup, self.assertRaisesRegex(SystemExit, "already exists"):
                    tool.sibling_keeping_relative_paths(package, cleanup)
                return 1
            with mock.patch.object(tool, "ROOT", root), mock.patch.object(tool.subprocess, "run") as run, mock.patch.object(tool, "executed", side_effect=count):
                run.return_value.stdout = manifest
                run.return_value.returncode = 0
                self.assertEqual(tool.run(entry, root, [])[1:], (1, "passed"))
            self.assertFalse(sibling.exists())

    def test_a_failure_before_the_build_releases_the_copy(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            package = root / "packages/Demo"
            package.mkdir(parents=True)
            (package / "Package.swift").touch()
            sibling = package.with_name(f"Demo.{tool.PLATFORM}")
            entry = {"package": "Demo", "suite": "DemoTests"}
            report = root / "DemoTests.xml"
            report.write_bytes(b"previous report")
            with mock.patch.object(tool, "ROOT", root), mock.patch.object(tool.subprocess, "run", side_effect=RuntimeError("manifest failed")):
                with self.assertRaisesRegex(RuntimeError, "manifest failed"):
                    tool.run(entry, root, [])
            self.assertFalse(sibling.exists())
            self.assertEqual(report.read_bytes(), b"previous report")


class VerdictTests(unittest.TestCase):
    def test_child_success_cannot_hide_a_failed_xunit_report(self):
        with tempfile.TemporaryDirectory(prefix="parser report ") as folder:
            root = Path(folder)
            runner = root / "tools/test-linux-parsers"
            runner.parent.mkdir()
            shutil.copyfile(TOOLS / "test-linux-parsers", runner)
            shutil.copyfile(TOOLS / "native_bash.py", runner.with_name("native_bash.py"))
            package = root / "packages/BoundedInflate"
            package.mkdir(parents=True)
            (package / "Package.swift").touch()
            fixture = root / "fixture.py"
            fixture.write_text("""
import json
import os
import sys
from pathlib import Path
args = sys.argv[2:]
if args == ["--version"]:
    print("fixture tools")
elif "dump-package" in args:
    print(json.dumps({"targets": [{"name": "BoundedMemoryTests", "type": "test", "dependencies": []}]}))
elif args[0] == "test":
    report = Path(args[args.index("--xunit-output") + 1])
    for key, path in (("XCTEST_REPORT", report), ("SWIFT_REPORT", report.with_name(report.stem + "-swift-testing.xml"))):
        if key in os.environ:
            path.write_text(os.environ[key])
    sys.exit(int(os.environ.get("CHILD_CODE", "0")))
else:
    sys.exit("unexpected fixture command")
""", encoding="utf-8")
            prefix = [sys.executable, str(fixture)]
            command = [sys.executable, "-B", str(runner), "--prefix",
                       subprocess.list2cmdline(prefix) if os.name == "nt" else shlex.join(prefix), "BoundedMemoryTests"]
            env = os.environ.copy()
            for key in ("GITHUB_STEP_SUMMARY", "XCTEST_REPORT", "SWIFT_REPORT", "CHILD_CODE"):
                env.pop(key, None)
            passed = '<testsuite><testcase name="control"/></testsuite>'
            skipped = '<testsuite><testcase name="skip"><skipped/></testcase></testsuite>'
            failed = '<testsuite><testcase name="broken"><failure message="mismatch"/></testcase></testsuite>'
            error = '<testsuite><testcase name="broken"><error message="crashed"/></testcase></testsuite>'
            cases = [
                ({"XCTEST_REPORT": failed}, 1, "failed"),
                ({"XCTEST_REPORT": error}, 1, "failed"),
                ({"XCTEST_REPORT": passed, "SWIFT_REPORT": failed}, 1, "failed"),
                ({"XCTEST_REPORT": passed, "SWIFT_REPORT": error}, 1, "failed"),
                ({"XCTEST_REPORT": passed, "SWIFT_REPORT": skipped}, 0, "passed"),
                ({"XCTEST_REPORT": passed, "CHILD_CODE": "1"}, 1, "failed"),
                ({"XCTEST_REPORT": skipped}, 1, "failed: no tests ran"),
            ]
            for values, expected, verdict in cases:
                with self.subTest(values=values):
                    result = subprocess.run(command, env=env | values, capture_output=True, text=True, timeout=15)
                    self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
                    self.assertRegex(result.stdout, rf"\| BoundedMemoryTests \| .* \| \d+ \| \d+ \| {verdict} \|")

    def test_manifest_and_report_failures_fail_only_their_suite(self):
        with tempfile.TemporaryDirectory(prefix="parser malformed report ") as folder:
            root = Path(folder)
            runner = root / "tools/test-linux-parsers"
            runner.parent.mkdir()
            shutil.copyfile(TOOLS / "test-linux-parsers", runner)
            shutil.copyfile(TOOLS / "native_bash.py", runner.with_name("native_bash.py"))
            package = root / "packages/RichTextEditorViews"
            package.mkdir(parents=True)
            (package / "Package.swift").touch()
            fixture = root / "fixture.py"
            fixture.write_text("""
import json
import os
import sys
from pathlib import Path
args = sys.argv[2:]
if args == ["--version"]:
    print("fixture tools")
elif "dump-package" in args:
    marker = Path(__file__).with_name("manifest.failed")
    if os.environ["REPORT_KIND"] == "manifest" and not marker.exists():
        marker.touch()
        sys.exit(1)
    targets = [{"name": name, "type": "test", "dependencies": []}
               for name in ("EditorButtonColorsTests", "EditorTextGeometryTests")]
    if os.environ["REPORT_KIND"] == "missing":
        targets.pop(0)
    elif os.environ["REPORT_KIND"] == "regular":
        targets[0]["type"] = "regular"
    print(json.dumps({"name": "RichTextEditorViews", "targets": targets}))
elif args[0] == "test":
    report = Path(args[args.index("--xunit-output") + 1])
    passed = '<testsuite><testcase name="control"/></testsuite>'
    malformed = '<?xml version="1.0"?><testsuites><testsuite><testcase name="interrupted">'
    if report.stem == "EditorButtonColorsTests":
        if os.environ["REPORT_KIND"] == "swift":
            report.write_text(passed)
            report.with_name(report.stem + "-swift-testing.xml").write_text(malformed)
        else:
            report.write_text(malformed)
        sys.exit(int(os.environ["CHILD_CODE"]))
    report.write_text(passed)
else:
    sys.exit("unexpected fixture command")
""", encoding="utf-8")
            prefix = [sys.executable, str(fixture)]
            command = [sys.executable, "-B", str(runner), "--prefix",
                       subprocess.list2cmdline(prefix) if os.name == "nt" else shlex.join(prefix),
                       "EditorButtonColorsTests", "EditorTextGeometryTests"]
            env = os.environ.copy()
            summary = root / "summary.md"
            for kind, code in (("xctest", "1"), ("xctest", "0"), ("swift", "0"),
                               ("manifest", "0"), ("missing", "0"), ("regular", "0")):
                with self.subTest(kind=kind, code=code):
                    summary.unlink(missing_ok=True)
                    result = subprocess.run(command, env=env | {"GITHUB_STEP_SUMMARY": str(summary),
                                           "REPORT_KIND": kind, "CHILD_CODE": code}, capture_output=True,
                                            text=True, timeout=15)
                    self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                    if kind == "manifest":
                        self.assertIn("EditorButtonColorsTests: cannot read", result.stderr)
                        self.assertIn("Package.swift", result.stderr)
                    elif kind in ("missing", "regular"):
                        self.assertIn("EditorButtonColorsTests: not a test target of RichTextEditorViews", result.stderr)
                    else:
                        self.assertIn("cannot read EditorButtonColorsTests test report", result.stderr)
                    self.assertNotIn("Traceback", result.stderr)
                    verdict = "failed" if kind in ("xctest", "swift") else "failed: manifest"
                    self.assertRegex(result.stdout, rf"\| EditorButtonColorsTests \| .* \| 0 \| \d+ \| {verdict} \|")
                    self.assertRegex(result.stdout, r"\| EditorTextGeometryTests \| .* \| 1 \| \d+ \| passed \|")
                    self.assertIn("| EditorTextGeometryTests |", summary.read_text(encoding="utf-8"))


class OverlapTests(unittest.TestCase):
    def test_an_overlapping_suite_does_not_remove_the_running_suites_report(self):
        with tempfile.TemporaryDirectory(prefix="Telegram parser overlap ") as folder:
            root = Path(folder)
            runner = root / "tools/test-linux-parsers"
            runner.parent.mkdir()
            shutil.copyfile(TOOLS / "test-linux-parsers", runner)
            shutil.copyfile(TOOLS / "native_bash.py", runner.with_name("native_bash.py"))
            package = root / "packages/RichTextEditorViews"
            package.mkdir(parents=True)
            (package / "Package.swift").touch()
            gate = root / "release-child"
            ready = root / "child-ready"
            fixture = root / "fixture.py"
            fixture.write_text("""
import json
import os
import sys
import time
from pathlib import Path
command = sys.argv[2:]
if command == ["--version"]:
    print("fixture tools")
elif "dump-package" in command:
    print(json.dumps({"targets": [{"name": name, "type": "test", "dependencies": []}
                                 for name in ("EditorButtonColorsTests", "EditorTextGeometryTests")]}))
elif command[0] == "test":
    report = Path(command[command.index("--xunit-output") + 1])
    report.write_text('<testsuite><testcase name="one"/></testsuite>')
    if "PARSER_FIXTURE_GATE" in os.environ:
        gate = Path(os.environ["PARSER_FIXTURE_GATE"])
        gate.with_name("child-ready").touch()
        deadline = time.monotonic() + 30
        while not gate.exists():
            if time.monotonic() >= deadline:
                sys.exit("fixture was not released")
            time.sleep(0.01)
else:
    sys.exit("unexpected fixture command")
""", encoding="utf-8")
            prefix = [sys.executable, str(fixture)]
            command = [sys.executable, "-B", str(runner), "--prefix", subprocess.list2cmdline(prefix) if os.name == "nt" else shlex.join(prefix)]
            report = root / ".build" / f"{tool.PLATFORM}-parsers" / "EditorButtonColorsTests.xml"
            env = os.environ.copy()
            env.pop("PARSER_FIXTURE_GATE", None)
            env.pop("GITHUB_STEP_SUMMARY", None)
            first = subprocess.Popen([*command, "EditorButtonColorsTests"], env=env | {"PARSER_FIXTURE_GATE": str(gate)}, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                deadline = time.monotonic() + 10
                while not ready.exists() and first.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.01)
                self.assertTrue(ready.exists(), "the first fixture did not reach its report")
                old = report.read_bytes()
                second = subprocess.run([*command, "EditorButtonColorsTests"], env=env, capture_output=True, text=True, timeout=10)
                self.assertNotEqual(second.returncode, 0)
                self.assertTrue(report.is_file(), "the overlapping run removed the active report")
                self.assertEqual(report.read_bytes(), old)
                self.assertIn("already exists", second.stderr)
            finally:
                gate.touch()
                try:
                    stdout, stderr = first.communicate(timeout=15)
                except subprocess.TimeoutExpired:
                    first.kill()
                    first.communicate()
                    raise
            self.assertEqual(first.returncode, 0, stderr)
            self.assertRegex(stdout, r"\| EditorButtonColorsTests \| .* \| 1 \| \d+ \| passed \|")
            self.assertFalse(package.with_name(f"RichTextEditorViews.{tool.PLATFORM}").exists())
            next_suite = subprocess.run([*command, "EditorTextGeometryTests"], env=env, capture_output=True, text=True, timeout=15)
            self.assertEqual(next_suite.returncode, 0, next_suite.stderr)
            self.assertEqual(report.read_bytes(), old)
            self.assertTrue(report.with_name("EditorTextGeometryTests.xml").is_file())


class SubmoduleTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform == "win32", "Windows command paths")
    def test_windows_prefix_preserves_backslashes(self):
        with tempfile.TemporaryDirectory(prefix="source tree ") as folder:
            root = Path(folder)
            nested = root / "nested"
            nested.mkdir()
            (nested / "runner.py").write_text('print("Tool version 1")\n', encoding="utf-8")
            prefix = f'"{sys.executable}" nested\\runner.py'
            args = ["test-linux-parsers", "--prefix", prefix, "BoundedMemoryTests"]
            def suite(entry, scratch, command):
                self.assertEqual(command, [sys.executable, r"nested\runner.py"])
                self.assertEqual(subprocess.check_output([*command, "swift", "--version"], text=True).strip(), "Tool version 1")
                return [], 1, "passed"
            previous = Path.cwd()
            try:
                os.chdir(root)
                with mock.patch("sys.argv", args), mock.patch.multiple(tool, ROOT=root, run=suite), \
                        mock.patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": ""}):
                    self.assertEqual(tool.main(), 0)
            finally:
                os.chdir(previous)

    def test_bridge_sources_follow_selected_suite_and_shard_without_a_toolchain(self):
        cases = [(["BoundedInflateTests"], True), (["HiddenSpaceTests"], True), (["LoomUIPortableTests"], True),
                 (["AlbumGeometryTests"], True), (["DraftSavesTests"], False),
                 (["ChatCompactRulesTests"], True),
                 (["DraftSavesTests", "ChatCompactRulesTests", "--shards", "2", "--shard", "1"], False),
                 (["DraftSavesTests", "ChatCompactRulesTests", "--shards", "2", "--shard", "2"], True),
                 (["BoundedMemoryTests"], False), (["UpdateDeltaTests"], True), (["WalletBackupEnvelopesTests"], True),
                 (["ContentDigestTests"], True), (["CallRulesTests"], True), (["LoomDeveloperBridgeTests"], True),
                 (["UpdateDeltaTests", "WalletBackupEnvelopesTests", "--shards", "2", "--shard", "1"], True),
                 (["UpdateDeltaTests", "WalletBackupEnvelopesTests", "--shards", "2", "--shard", "2"], True),
                 (["BoundedMemoryTests", "WalletBackupEnvelopesTests", "--shards", "2", "--shard", "1"], False),
                 (["BoundedMemoryTests", "WalletBackupEnvelopesTests", "--shards", "2", "--shard", "2"], True),
                 (["ContentDigestTests", "BoundedInflateTests", "--shards", "2", "--shard", "1"], True),
                 (["ContentDigestTests", "BoundedInflateTests", "--shards", "2", "--shard", "2"], True)]
        with mock.patch.object(tool.subprocess, "run", side_effect=AssertionError("ran a command")):
            for args, needs in cases:
                with self.subTest(args=args), mock.patch("sys.argv", ["test-linux-parsers", "--submodules", *args]), mock.patch("builtins.print") as output:
                    self.assertEqual(tool.main(), 0)
                    self.assertEqual(output.call_args_list, [mock.call("packages/Loom\nsubmodules/tlottie")] if needs else [])

    def test_bridge_runs_once_on_host_before_link_and_propagates_failure(self):
        args = ["test-linux-parsers", "--prefix", "container", "ContentDigestTests", "BoundedInflateTests", "PictureCompressionTests"]
        with tempfile.TemporaryDirectory(prefix="source tree ") as folder, mock.patch("sys.argv", args), mock.patch("builtins.print"):
            root = Path(folder)
            crate = root / "packages/Loom/rust/bridge/Cargo.toml"
            crate.parent.mkdir(parents=True)
            with mock.patch.multiple(tool, ROOT=root), mock.patch.object(tool.subprocess, "run", side_effect=AssertionError("ran a command")):
                with self.assertRaisesRegex(SystemExit, "git submodule update --init -- packages/Loom"):
                    tool.main()
            crate.touch()
            (root / "submodules/tlottie/src").mkdir(parents=True)
            script = root / "rust/app/build.sh"
            cases = [(args, False, ["bridge", "ContentDigestTests", "BoundedInflateTests", "PictureCompressionTests"]),
                     ([*args[:3], "DraftSavesTests", "AlbumGeometryTests"], False, ["DraftSavesTests", "bridge", "AlbumGeometryTests"]),
                     (args, True, ["bridge"]),
                     ([*args[:3], "ContentDigestTests", "TextDetectionTests"], False, ["bridge", "ContentDigestTests", "TextDetectionTests"]),
                     ([*args[:3], "TextDetectionTests"], True, ["bridge"]),
                     ([*args[:3], "PickerLifecycleTests"], False, ["PickerLifecycleTests"]),
                     ([*args[:3], "LoomUIPortableTests"], False, ["bridge", "LoomUIPortableTests"])]
            for name in ("ContentDigestTests", "WalletBackupEnvelopesTests", "CallRulesTests", "LoomDeveloperBridgeTests"):
                cases.append(([*args[:3], name], False, ["bridge", name]))
            for selected, fail, expected in cases:
                events = []

                def command(argv, **kwargs):
                    if argv[0] == "host-bash":
                        self.assertEqual(argv, ["host-bash", str(script)])
                        self.assertTrue(kwargs["check"])
                        events.append("bridge")
                        if fail:
                            raise subprocess.CalledProcessError(1, argv)
                    else:
                        self.assertEqual((argv[0], argv[-1]), ("container", "--version"))
                    return subprocess.CompletedProcess(argv, 0, stdout="version\n")

                def suite(entry, scratch, prefix):
                    self.assertEqual(prefix, ["container"])
                    events.append(entry["suite"])
                    return [], 1, "passed"

                with self.subTest(args=selected, fail=fail), mock.patch("sys.argv", selected), mock.patch.multiple(tool, ROOT=root, run=suite, sandbox=lambda: {}), \
                        mock.patch.object(tool.shutil, "which", return_value="host-bash"), mock.patch.object(tool.subprocess, "run", side_effect=command), \
                        mock.patch.dict(tool.os.environ, {"GITHUB_STEP_SUMMARY": ""}):
                    if fail:
                        with self.assertRaises(subprocess.CalledProcessError):
                            tool.main()
                    else:
                        self.assertEqual(tool.main(), 0)
                    self.assertEqual(events, expected)

    def test_suites_using_strings_request_loom_when_run_alone(self):
        for suite in ("ColorPaletteTests", "SettingsUIAccountResetTests", "BrowserShortcutTests"):
            with self.subTest(suite=suite):
                command = [sys.executable, "-B", str(TOOLS / "test-linux-parsers"), "--submodules", suite]
                self.assertIn("packages/Loom", subprocess.check_output(command, text=True).splitlines())

    def test_text_detection_requires_bridge_sources_before_anything_runs(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            loom = root / "packages/Loom"
            loom.mkdir(parents=True)
            (loom / "Package.swift").touch()
            with mock.patch.object(tool, "ROOT", root), mock.patch("sys.argv", ["test-linux-parsers", "TextDetectionTests"]), \
                    mock.patch.object(tool.subprocess, "run", side_effect=AssertionError("ran a command")):
                with self.assertRaisesRegex(SystemExit, "git submodule update --init -- packages/Loom"):
                    tool.main()

    def test_missing_submodule_is_named_before_anything_runs(self):
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "packages/Loom").mkdir(parents=True)
            with mock.patch.object(tool, "ROOT", Path(folder)), mock.patch("sys.argv", ["test-linux-parsers", "LoomAssetTests"]), mock.patch.object(tool.subprocess, "run", side_effect=AssertionError("ran a command")):
                with self.assertRaises(SystemExit) as stopped:
                    tool.main()
        self.assertIn("git submodule update --init -- packages/Loom", str(stopped.exception.code))


if __name__ == "__main__":
    unittest.main()
