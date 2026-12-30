import concurrent.futures
import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import unittest.mock
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True

loader = importlib.machinery.SourceFileLoader("lint_linux", str(TOOLS / "lint-linux"))
spec = importlib.util.spec_from_loader("lint_linux", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)

COMPILER = """#!/usr/bin/env python3
import json, sys
with open(sys.argv[1][1:]) as handle:
    arguments = [json.loads(line) for line in handle]
for path in arguments:
    if path.endswith(".swift"):
        for number, line in enumerate(open(path), 1):
            if "import AppKit" in line:
                sys.exit(f"{path}:{number}:1: error: no such module 'AppKit'")
"""


class FakeToolchain:
    flags, clang_flags, has_kernel_headers, version, clang = [], [], True, "fake", "false"

    def __init__(self, architecture):
        self.swiftc = FakeToolchain.compiler


def target(name, *dependencies, kind="regular", **fields):
    return {"name": name, "type": kind, "dependencies": list(dependencies), "settings": [], "exclude": [], "resources": [], **fields}


def product(name, package, platforms=None):
    return {"product": [name, package, None, {"platformNames": platforms} if platforms else None]}


class LintLinuxTests(unittest.TestCase):
    def test_nonpositive_jobs_fail_before_toolchain(self):
        for jobs in ("0", "-1"):
            with self.subTest(jobs=jobs), tempfile.TemporaryDirectory() as folder:
                result = subprocess.run([sys.executable, "-B", str(TOOLS / "lint-linux"), "--jobs", jobs,
                                         "--root", folder], capture_output=True, text=True, env={"PATH": ""})
                self.assertEqual(result.returncode, 2)
                self.assertIn("--jobs must be a positive integer", result.stderr)
                self.assertNotIn("Traceback", result.stderr)
                self.assertEqual(list(Path(folder).iterdir()), [])

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = os.path.realpath(self.directory.name)
        self.cache = os.path.join(self.root, "cache")
        FakeToolchain.compiler = self.write("compiler", COMPILER)
        os.chmod(FakeToolchain.compiler, 0o755)
        os.mkdir(os.path.join(self.root, "tools"))
        self.originals = lint.Toolchain, lint.dump
        lint.Toolchain, lint.dump = FakeToolchain, self.dump

    def tearDown(self):
        lint.Toolchain, lint.dump = self.originals
        self.directory.cleanup()

    def dump(self, folder, linux, cache, engine=None):
        manifest = Path(folder) / "manifest.json"
        mac_manifest = manifest.with_name("manifest-macos.json")
        engine_manifest = manifest.with_name("manifest-engine.json")
        if linux and engine and engine_manifest.exists():
            manifest = engine_manifest
        if not linux and mac_manifest.exists():
            manifest = mac_manifest
        with manifest.open(encoding="utf-8") as handle:
            return json.load(handle)

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as handle:
            handle.write(text)
        return full

    def package(self, name, targets, dependencies=(), folder="packages", sources=None):
        links = [{"fileSystem": [{"identity": other.lower(), "nameForTargetDependencyResolutionOnly": other, "path": os.path.join(self.root, place, other)}]} for place, other in dependencies]
        self.write(f"{folder}/{name}/Package.swift", "")
        self.write(f"{folder}/{name}/manifest.json", json.dumps({
            "targets": targets, "dependencies": links, "products": [{"name": item["name"], "targets": [item["name"]]} for item in targets]}))
        for item in targets:
            self.write(f"{folder}/{name}/{item.get('path') or 'Sources/' + item['name']}/File.swift", (sources or {}).get(item["name"], "import Foundation\n"))

    def package_with_hidden_mac_service(self):
        view = unittest.mock.patch.object(lint, "HOST_VIEW", {"packages/Base"})
        view.start()
        self.addCleanup(view.stop)
        self.package("Base", [target("Base"), target("Service")], sources={"Service": "import AppKit\n"})
        manifest = Path(self.root) / "packages/Base/manifest.json"
        manifest.rename(manifest.with_name("manifest-macos.json"))
        self.package("Base", [target("Base")])

    def run_lint(self, *arguments):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = lint.main(["--root", self.root, "--cache", self.cache, *arguments])
        return code, output.getvalue()

    def recorded(self):
        with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
            return json.load(handle)

    def two_packages(self, base="import Foundation\n", feature="import Base\n"):
        self.package("Base", [target("Base")], sources={"Base": base})
        self.package("Feature", [target("Feature", product("Base", "Base")), target("FeatureTests", kind="test")], [("packages", "Base")], sources={"Feature": feature})

    def test_the_manifest_is_read_as_the_named_system_reads_it(self):
        source = "#if os(macOS)\n#elseif os(Linux)\n#endif"
        self.assertEqual(lint.view(source, "Linux"), "#if false\n#elseif true\n#endif")
        self.assertEqual(lint.view(source, "macOS"), "#if true\n#elseif false\n#endif")

    def test_a_manifest_that_asks_for_the_engine_gets_the_one_of_the_run(self):
        folder = os.path.dirname(self.write("packages/Asks/Package.swift", "import PackageDescription\n"))
        answers = []

        def run(command, env, **_):
            answers.append(env["TELEGRAM_ENGINE"])
            return unittest.mock.Mock(returncode=0, stdout=json.dumps({"engine": env["TELEGRAM_ENGINE"]}))

        dump = self.originals[1]
        with unittest.mock.patch.dict(os.environ, {"TELEGRAM_ENGINE": "/stale"}), unittest.mock.patch.object(lint.subprocess, "run", run):
            for engine in (None, "/engine", None, "/engine", "/other"):
                self.assertEqual(dump(folder, True, self.cache, engine), {"engine": engine or ""})
        self.assertEqual(answers, ["", "/engine", "/other"])

    @unittest.skipUnless(shutil.which("swift"), "reads a package manifest with a real Swift toolchain")
    def test_every_host_reads_a_package_with_its_mac_graph(self):
        manifest = """// swift-tools-version:5.5
import Foundation
import PackageDescription
#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let package = Package(name: portableOnly ? "Portable" : "Mac")
"""
        self.write("packages/Base/Package.swift", manifest)
        self.write("packages/Engine/Package.swift", manifest + 'let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"]\n')
        with unittest.mock.patch.dict(os.environ, {"LOOM_PORTABLE": "1"}):
            for folder in ("packages/Base", "packages/Engine"):
                for linux, name in ((False, "Mac"), (True, "Portable")):
                    self.assertEqual(self.originals[1](os.path.join(self.root, folder), linux, self.cache)["name"], name, folder)

    @unittest.skipUnless(shutil.which("swift"), "reads the CLI manifest with a real Swift toolchain")
    def test_telegram_cli_uses_the_portable_loom_tools(self):
        graph = lint.Graph(self.root, self.cache)
        package = "packages/LoomTelegramCLI"
        source = (TOOLS.parent / package / "Package.swift").read_text()
        folder = os.path.dirname(self.write(package + "/Package.swift", source))
        with unittest.mock.patch.object(lint, "dump", self.originals[1]):
            manifest = graph.read(folder, self.cache)
        cli = next(target for target in manifest["targets"] if target["name"] == "loomc-telegram")
        products = {item["product"][0] for item in cli["dependencies"] if "product" in item}
        self.assertIn("LoomTools", products)
        self.assertNotIn("LoomCommandLine", products)

    def test_records_the_modules_that_compile_and_fails_when_one_stops(self):
        self.two_packages()
        code, _ = self.run_lint("--update-baseline")
        self.assertEqual(code, 0)
        self.assertEqual(self.recorded(), {"total": 2, "packages": ["Base", "Feature"], "modules": {"Base": ["Base"], "Feature": ["Feature"]}})
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write("packages/Feature/Sources/Feature/File.swift", "import AppKit\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("packages/Feature/Sources/Feature/File.swift:1: no such module 'AppKit'", output)

    def test_creates_the_baseline_in_a_root_without_tools(self):
        os.rmdir(os.path.join(self.root, "tools"))
        self.package("Base", [target("Base")])
        self.assertEqual(self.run_lint("Base", "--update-baseline")[0], 0)
        self.assertEqual(self.recorded(), {"total": 1, "packages": ["Base"], "modules": {"Base": ["Base"]}})
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_a_failed_baseline_replacement_preserves_the_previous_file(self):
        self.package("Base", [target("Base")])
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        baseline = Path(self.root) / lint.BASELINE
        previous = baseline.read_bytes()
        self.package("Feature", [target("Feature")])
        with unittest.mock.patch.object(lint.os, "replace", side_effect=OSError("cannot replace file")):
            code, output = self.run_lint("--update-baseline")
        self.assertEqual(code, 2)
        self.assertIn(f"cannot write {lint.BASELINE}", output)
        self.assertEqual(baseline.read_bytes(), previous)
        self.assertEqual(list(baseline.parent.iterdir()), [baseline])

    def test_explicit_selection_fails_for_an_unrecorded_module(self):
        self.package("Probe", [target("Working"), target("Broken")], sources={"Broken": "import AppKit\n"})
        self.assertEqual(self.run_lint("Working", "--update-baseline")[0], 0)
        self.assertEqual(self.run_lint("--ci")[0], 0)
        for selection in ("Broken", "Probe"):
            with self.subTest(selection=selection):
                code, text = self.run_lint(selection)
                self.assertEqual(code, 1)
                self.assertIn("Selected modules that do not compile for Linux", text)
                self.assertNotIn("linux ok", text)
                code, text = self.run_lint(selection, "--json")
                self.assertEqual(code, 1)
                self.assertEqual(json.loads(text)["failed"], ["Broken"])

    def git(self, *args):
        subprocess.run(["git", "-C", self.root, *args], check=True, capture_output=True)

    @unittest.skipUnless(shutil.which("git"), "requires Git")
    def test_sparse_checkout_cannot_hide_a_compile_failure_or_drop_a_package(self):
        self.two_packages()
        self.write("packages/Feature/Sources/Feature/Visible/Good.swift", "import Foundation\n")
        broken = "packages/Feature/Sources/Feature/Hidden/Bad.swift"
        self.write(broken, "import Foundation\n")
        self.git("init", "-q")
        self.git("add", "packages")
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        baseline = Path(self.root, lint.BASELINE).read_bytes()
        self.git("add", lint.BASELINE)
        self.write(broken, "import AppKit\n")
        self.git("add", broken)
        self.assertEqual(self.run_lint("--ci")[0], 1)
        self.git("sparse-checkout", "init", "--cone")
        for paths in (["packages/Base", "packages/Feature/Sources/Feature/Visible", "tools"],
                      ["packages/Base", "tools"]):
            self.git("sparse-checkout", "set", *paths)
            self.assertFalse(Path(self.root, broken).exists())
            for mode in ("--ci", "--update-baseline"):
                code, output = self.run_lint(mode)
                self.assertEqual(code, 2, output)
                self.assertIn("sparse checkout omits", output)
                self.assertEqual(Path(self.root, lint.BASELINE).read_bytes(), baseline)
        self.git("sparse-checkout", "disable")
        self.assertEqual(self.run_lint("--ci")[0], 1)

    def test_an_update_never_drops_a_module_that_fails(self):
        self.two_packages()
        self.run_lint("--update-baseline")
        self.write("packages/Feature/Sources/Feature/File.swift", "import AppKit\n")
        self.assertEqual(self.run_lint("--update-baseline")[0], 1)
        self.assertEqual(self.recorded()["modules"]["Feature"], ["Feature"])

    def test_an_update_drops_a_deleted_module(self):
        self.two_packages()
        self.run_lint("--update-baseline")
        self.package("Feature", [target("Renamed")])
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(self.recorded()["modules"], {"Base": ["Base"], "Feature": ["Renamed"]})

    def test_names_the_module_that_blocks_the_ones_above_it(self):
        self.two_packages(base="import AppKit\n")
        code, output = self.run_lint("--all")
        self.assertEqual(code, 0)
        self.assertIn("Feature/Feature: blocked by Base", output)
        self.assertIn("linux: 0 modules compile, 0 whole packages", output)

    def test_a_dependency_for_macos_only_does_not_count(self):
        self.package("Mac", [target("Mac")], sources={"Mac": "import AppKit\n"})
        self.package("Feature", [target("Feature", product("Mac", "Mac", ["macos"]))], [("packages", "Mac")])
        self.assertIn("Feature/Feature: compiles", self.run_lint("Feature")[1])

    def test_a_missing_product_blocks_its_users(self):
        self.package("Feature", [target("Feature", product("Gone", "Gone"))])
        self.assertIn("Feature/Feature: blocked by Gone (no Linux product)", self.run_lint("Feature")[1])

    def test_engine_modules_replace_the_submodules(self):
        self.package("Core", [target("Core")], folder="submodules", sources={"Core": "import AppKit\n"})
        self.package("Feature", [target("Feature", product("Core", "Core"))], [("submodules", "Core")])
        self.package("tree", [target("Core")], folder="engine")
        self.assertIn("Feature/Feature: compiles", self.run_lint("Feature", "--engine", os.path.join(self.root, "engine/tree"))[1])
        self.assertIn("Feature/Feature: blocked by the engine tree", self.run_lint("Feature")[1])

    def test_engine_takes_a_package_of_the_repository(self):
        self.package("Services", [target("Services")])
        self.package("Feature", [target("Feature", product("Core", "Core"))], [("submodules", "Core")])
        self.package("tree", [target("Core", product("Services", "Services"))], [("elsewhere", "Services")], folder="engine")
        self.assertIn("Feature/Feature: compiles", self.run_lint("Feature", "--engine", os.path.join(self.root, "engine/tree"))[1])

    def test_skips_recorded_modules_without_the_engine_instead_of_failing(self):
        self.test_engine_modules_replace_the_submodules()
        self.run_lint("--update-baseline", "--engine", os.path.join(self.root, "engine/tree"))
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 0)
        self.assertIn("skipped 1 recorded modules", output)

    def engine_package(self, *extra):
        view = unittest.mock.patch.object(lint, "HOST_VIEW", {"packages/Pages"})
        view.start()
        self.addCleanup(view.stop)
        self.package("tree", [target("Engine")], folder="engine")
        self.package("Pages", [target("Core"), *extra], [("engine", "tree")])
        manifest = Path(self.root, "packages/Pages/manifest.json")
        manifest.replace(manifest.with_name("manifest-engine.json"))
        self.package("Pages", [target("Core")])
        return "--engine", os.path.join(self.root, "engine/tree")

    def test_updates_without_the_engine_keep_recorded_targets_for_the_next_engine_check(self):
        engine = self.engine_package(target("Renderer", product("Engine", "tree")))
        self.package("Other", [target("Other")])
        self.assertEqual(self.run_lint("--update-baseline", *engine)[0], 0)
        expected = {"total": 3, "packages": ["Other", "Pages"], "modules": {"Other": ["Other"], "Pages": ["Core", "Renderer"]}}
        self.assertEqual(self.recorded(), expected)
        self.write("packages/Pages/Sources/Renderer/File.swift", "import AppKit\n")
        for names in ((), ("Other",)):
            with self.subTest(names=names):
                code, output = self.run_lint("--update-baseline", "--json", *names)
                self.assertEqual(code, 0, output)
                self.assertNotIn("Renderer", json.loads(output)["packages"].get("Pages", {}))
                self.assertEqual(self.recorded(), expected)
                code, output = self.run_lint("--ci", *engine)
                self.assertEqual(code, 1, output)
                self.assertIn("Pages/Renderer", output)

    def test_a_renamed_engine_target_counts_only_after_it_passes(self):
        engine = self.engine_package(target("Old"))
        self.assertEqual(self.run_lint("--update-baseline", *engine)[0], 0)
        self.engine_package(target("New"))
        for _ in range(2):
            self.assertEqual(self.run_lint("--update-baseline")[0], 0)
            self.assertEqual(self.recorded(), {"total": 1, "packages": [], "modules": {"Pages": ["Core"]}})
        self.assertEqual(self.run_lint("--update-baseline", *engine)[0], 0)
        self.assertEqual(self.recorded(), {"total": 2, "packages": ["Pages"], "modules": {"Pages": ["Core", "New"]}})
        self.engine_package(target("New", path="Tests/Helper"), target("Suite", kind="test"))
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(self.recorded(), {"total": 1, "packages": ["Pages"], "modules": {"Pages": ["Core"]}})

    def test_an_unreadable_engine_view_leaves_the_baseline_intact(self):
        engine = self.engine_package(target("Renderer"))
        self.assertEqual(self.run_lint("--update-baseline", *engine)[0], 0)
        before = Path(self.root, lint.BASELINE).read_bytes()

        def unreadable(folder, linux, cache, engine=None):
            if engine:
                raise RuntimeError("cannot read Pages with the engine")
            return self.dump(folder, linux, cache)

        with unittest.mock.patch.object(lint, "dump", unreadable):
            self.assertEqual(self.run_lint("--ci")[0], 0)
            code, output = self.run_lint("--update-baseline")
        self.assertEqual(code, 2, output)
        self.assertIn("cannot read Pages with the engine", output)
        self.assertEqual(Path(self.root, lint.BASELINE).read_bytes(), before)

    def test_test_helpers_are_not_recorded(self):
        self.package("Feature", [target("Feature"), target("Helper", path="Tests/Helper")])
        self.run_lint("--update-baseline")
        self.assertEqual(self.recorded()["modules"], {"Feature": ["Feature"]})

    def test_modules_without_the_headers_of_a_native_library_are_skipped_with_their_users(self):
        headers = os.path.join(self.root, "native/include")
        setting = {"tool": "c", "kind": {"unsafeFlags": {"_0": ["-I" + headers]}}}
        self.package("Base", [target("Base"), target("Native", settings=[setting]), target("User", {"byName": ["Native", None]})])
        os.makedirs(headers)
        self.run_lint("--update-baseline")
        os.rmdir(headers)
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 0)
        self.assertIn("skipped 2 recorded modules that need the headers in native/include", output)

    def test_a_listed_native_library_is_used_through_its_headers(self):
        self.package("Wallet", [target("Library", kind="binary", path="Library.xcframework"), target("Wallet", {"byName": ["Library", None]})])
        self.assertIn("Wallet/Wallet: blocked by Library", self.run_lint("--all")[1])
        self.write(lint.ALLOW, json.dumps({"linux_libraries": {"Wallet/Library": "written in Rust"}}))
        self.assertIn("Wallet/Wallet: blocked by the headers in packages/Wallet/Library.xcframework", self.run_lint("--all")[1])
        self.write("packages/Wallet/Library.xcframework/macos/Headers/module.modulemap", "module Library {}")
        self.run_lint("--update-baseline")
        self.assertEqual(self.recorded()["modules"], {"Wallet": ["Wallet"]})

    def test_a_listed_native_library_is_used_through_the_headers_of_its_linux_build(self):
        self.package("Wallet", [target("Library", kind="binary", path="Library.xcframework"), target("Wallet", {"byName": ["Library", None]})])
        self.write(lint.ALLOW, json.dumps({"linux_libraries": {"Wallet/Library": "written in Rust"}}))
        self.write("packages/Wallet/Sources/Library/module.modulemap", "module Library {}")
        self.assertIn("Wallet/Wallet: compiles", self.run_lint("Wallet")[1])

    @unittest.skipUnless(shutil.which("swift"), "reads a package manifest with a real Swift toolchain")
    def test_a_package_with_a_mac_library_is_read_with_its_mac_graph(self):
        self.write("packages/Base/Package.swift", """// swift-tools-version:5.5
import PackageDescription
#if os(macOS)
let library: Target = .binaryTarget(name: "Mac", path: "Mac.xcframework")
#else
let library: Target = .systemLibrary(name: "Portable", path: "Portable")
#endif
let package = Package(name: "Base", targets: [library])
""")
        for linux, name in ((False, "Mac"), (True, "Portable")):
            self.assertEqual(self.originals[1](os.path.join(self.root, "packages/Base"), linux, self.cache)["targets"][0]["name"], name)

    def test_a_mac_only_module_does_not_count_but_blocks_its_users(self):
        self.package("Base", [target("Base"), target("Service")], sources={"Service": "import AppKit\n"})
        self.package("Feature", [target("Feature", product("Service", "Base"))], [("packages", "Base")])
        self.write(lint.ALLOW, json.dumps({"mac_only": {"Base/Service": "runs in an XPC service"}}))
        self.run_lint("--update-baseline")
        self.assertEqual(self.recorded(), {"total": 1, "packages": ["Base"], "modules": {"Base": ["Base"]}})
        output = self.run_lint("--all")[1]
        self.assertIn("Base/Service: Mac only: runs in an XPC service", output)
        self.assertIn("Feature/Feature: blocked by Service (Mac only)", output)

    def test_a_visible_mac_only_entry_reads_its_package_once(self):
        self.two_packages()
        self.write(lint.ALLOW, json.dumps({"mac_only": {"Base/Base": "a Mac host"}}))
        with unittest.mock.patch.object(lint, "dump", wraps=self.dump) as dump:
            code, output = self.run_lint("Base", "--json")
        self.assertEqual(code, 0, output)
        self.assertEqual(json.loads(output)["packages"]["Base"]["Base"]["state"], "mac")
        self.assertEqual(sorted(os.path.basename(call.args[0]) for call in dump.call_args_list), ["Base", "Feature"])

    def test_a_hidden_mac_only_entry_is_valid_without_adding_it_to_the_linux_graph(self):
        self.package_with_hidden_mac_service()
        self.write(lint.ALLOW, json.dumps({"mac_only": {"Base/Service": "runs in an XPC service"}}))
        code, output = self.run_lint("--update-baseline", "--json")
        self.assertEqual(code, 0, output)
        self.assertEqual(set(json.loads(output)["packages"]["Base"]), {"Base"})
        self.assertEqual(self.recorded()["modules"], {"Base": ["Base"]})

    def test_a_mac_only_name_must_exist_in_its_own_package(self):
        self.package_with_hidden_mac_service()
        self.package("Other", [target("Servcie")])
        self.write(lint.ALLOW, json.dumps({"mac_only": {
            "Base/Service": "runs in an XPC service",
            "Base/Servcie": "misspelled service",
            "Missing/Service": "missing owner",
        }}))
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 2, output)
        self.assertIn("Base/Servcie", output)
        self.assertIn("Missing/Service", output)
        self.assertNotIn("Base/Service", output)

    def test_a_linux_library_must_exist_in_the_linux_graph(self):
        self.package_with_hidden_mac_service()
        self.write(lint.ALLOW, json.dumps({"linux_libraries": {"Base/Service": "native library"}}))
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 2, output)
        self.assertIn("no module Base/Service", output)

    def test_a_mac_only_module_needs_a_reason_and_must_exist(self):
        self.two_packages()
        self.write(lint.ALLOW, json.dumps({"mac_only": {"Base/Base": " "}}))
        self.assertEqual(self.run_lint("--ci")[0], 2)
        self.write(lint.ALLOW, json.dumps({"mac_only": {"Base/Gone": "deleted"}}))
        self.assertIn("no module Base/Gone", self.run_lint("--ci")[1])

    def test_a_recorded_module_cannot_become_mac_only(self):
        self.two_packages()
        self.run_lint("--update-baseline")
        self.write(lint.ALLOW, json.dumps({"mac_only": {"Feature/Feature": "a shortcut"}}))
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("Feature/Feature: blocked by Feature (Mac only)", output)

    def test_a_recorded_mac_only_module_hidden_on_linux_is_not_deleted(self):
        self.package("Base", [target("Base"), target("Service")])
        code, output = self.run_lint("--update-baseline")
        self.assertEqual(code, 0, output)
        baseline = self.recorded()
        self.assertEqual(baseline["modules"], {"Base": ["Base", "Service"]})

        self.package_with_hidden_mac_service()
        self.write(lint.ALLOW, json.dumps({"mac_only": {"Base/Service": "runs in an XPC service"}}))
        for argument in ("--ci", "--update-baseline"):
            with self.subTest(argument=argument):
                code, output = self.run_lint(argument)
                self.assertEqual(code, 1, output)
                self.assertIn("Base/Service", output)
                self.assertEqual(self.recorded()["modules"], baseline["modules"])

    def test_refuses_an_edited_baseline(self):
        self.two_packages()
        self.write(lint.BASELINE, json.dumps({"total": 5, "modules": {"Base": ["Base"]}}))
        self.assertEqual(self.run_lint("--ci")[0], 2)

    def test_a_baseline_that_is_not_an_object_reports_baseline_error(self):
        self.package("Base", [target("Base")])
        for text in ("[]", "null", '"modules"'):
            with self.subTest(text=text):
                self.write(lint.BASELINE, text)
                for argument in ("--ci", "--update-baseline"):
                    code, output = self.run_lint(argument)
                    self.assertEqual(code, 2)
                    self.assertEqual(output, f"error: {lint.BASELINE}: expected a JSON object\n")
                with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
                    self.assertEqual(handle.read(), text)

    def test_rejects_invalid_module_lists_and_totals_without_rewriting_the_baseline(self):
        baseline = Path(self.root, lint.BASELINE)
        cases = [(1, None), (1, "A"), (1, {"A": True}), (1, [42]), (2, ["A", []]),
                 (True, ["A"]), (False, []), (1.0, ["A"]), (1.5, ["A"])]
        for total, names in cases:
            data = json.dumps({"total": total, "modules": {"Base": names}}).encode()
            for mode in ("--ci", "--update-baseline"):
                with self.subTest(total=total, names=names, mode=mode):
                    baseline.write_bytes(data)
                    code, output = self.run_lint(mode)
                    self.assertEqual(code, 2)
                    self.assertTrue(output.startswith(f"error: {lint.BASELINE}:"), output)
                    self.assertEqual(baseline.read_bytes(), data)

    def test_nested_native_headers_invalidate_dependents(self):
        self.package("Wallet", [target("Library", kind="binary", path="Library.xcframework"), target("Wallet", {"byName": ["Library", None]})])
        self.write(lint.ALLOW, json.dumps({"linux_libraries": {"Wallet/Library": "written in Rust"}}))
        self.write("packages/Wallet/Sources/Library/module.modulemap", "module Library {}")
        header = "packages/Wallet/Sources/Library/detail/API.h"
        path = Path(self.write(header, "#define VERSION 1"))
        self.assertEqual(self.compiled_after(lambda: self.write(header, "#define VERSION 2")), ["Wallet"])
        self.assertEqual(self.compiled_after(lambda: path.rename(path.with_name("New.h"))), ["Wallet"])

    def test_reuses_results_until_a_source_changes(self):
        self.two_packages()
        self.run_lint()
        compiled = os.listdir(os.path.join(self.cache, "modules"))
        self.run_lint()
        self.assertEqual(sorted(os.listdir(os.path.join(self.cache, "modules"))), sorted(compiled))
        self.write("packages/Base/Sources/Base/File.swift", "import Foundation\npublic let changed = 1\n")
        self.run_lint()
        self.assertEqual(len(os.listdir(os.path.join(self.cache, "modules"))), 4)

    def compiled_after(self, change):
        self.run_lint()
        before = set(os.listdir(os.path.join(self.cache, "modules")))
        self.run_lint()
        self.assertEqual(set(os.listdir(os.path.join(self.cache, "modules"))), before)
        change()
        self.run_lint()
        return sorted(name.rsplit("-", 1)[0] for name in set(os.listdir(os.path.join(self.cache, "modules"))) - before)

    def test_a_header_outside_the_module_compiles_it_and_its_users_again(self):
        search = {"tool": "cxx", "kind": {"headerSearchPath": {"_0": "../../../../native/include"}}}
        self.package("Base", [target("Base", settings=[search]), target("Other")])
        self.package("Feature", [target("Feature", product("Base", "Base"))], [("packages", "Base")])
        self.write("native/include/deep/Rules.h", "int first;\n")
        self.assertEqual(self.compiled_after(lambda: self.write("native/include/deep/Rules.h", "int second;\n")), ["Base", "Feature"])
        self.write("native/include/whole.c", "int first;\n")
        self.assertEqual(self.compiled_after(lambda: self.write("native/include/whole.c", "int second;\n")), ["Base", "Feature"])

    def test_a_split_include_flag_tracks_headers_and_invalidates_only_its_users(self):
        folder = Path(self.root, "external headers")
        setting = {"tool": "cxx", "kind": {"unsafeFlags": {"_0": ["-I", str(folder)]}}}
        self.package("Base", [target("Base", settings=[setting]), target("Other")])
        self.package("Feature", [target("Feature", product("Base", "Base"))], [("packages", "Base")])
        header = Path(self.write("external headers/detail/Rules.h", "int first;"))
        self.assertEqual(self.compiled_after(lambda: header.write_text("int second;")), ["Base", "Feature"])
        self.assertEqual(self.compiled_after(header.unlink), ["Base", "Feature"])
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        shutil.rmtree(folder)
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 0, output)
        self.assertIn("skipped 2 recorded modules that need the headers in external headers", output)

    def test_a_module_that_moves_to_another_package_is_compiled_again(self):
        self.package("Rows", [target("Hits")])

        def move():
            shutil.rmtree(os.path.join(self.root, "packages/Rows"))
            self.package("Chat", [target("Hits")])
        self.assertEqual(self.compiled_after(move), ["Hits"])

    def test_an_excluded_header_compiles_the_module_again(self):
        self.package("Base", [target("Base", exclude=["data"])])
        self.write("packages/Base/Sources/Base/data/Icons.inc", "1\n")
        self.assertEqual(self.compiled_after(lambda: self.write("packages/Base/Sources/Base/data/Icons.inc", "2\n")), ["Base"])

    def test_generated_app_data_compiles_the_module_again(self):
        self.package("Base", [target("Base", pluginUsages=[{"plugin": ["AppDataPlugin", None]}]), target("Other")])
        self.write("tools/loom-bindings", "import shutil, sys\nshutil.copyfile(*sys.argv[2:])\n")
        catalog = "packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json"
        self.write(catalog, "import Foundation\n")
        self.assertEqual(self.compiled_after(lambda: self.write(catalog, "import AppKit\n")), ["Base"])
        self.assertIn("Base/Base: 1 errors", self.run_lint("Base")[1])

    def test_failed_second_app_data_generation_does_not_start_swift(self):
        self.package("Base", [target("Base", pluginUsages=[{"plugin": ["AppDataPlugin", None]}])])
        self.write("tools/loom-bindings", """from pathlib import Path
import sys
marker = Path(sys.argv[2]).with_suffix(".first")
if marker.exists():
    sys.exit("AppData catalog failed on second generation")
marker.touch()
Path(sys.argv[3]).write_text("import Foundation\\n", encoding="utf-8")
""")
        self.write("packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json", "[]")
        _, output = self.run_lint("Base")
        self.assertIn("Base/Base: 1 errors", output)
        self.assertIn("loom-bindings: AppData catalog failed on second generation", output)
        self.assertEqual(list(Path(self.cache).glob("modules/*/arguments")), [])

    def test_two_runs_at_once_compile_a_module_only_once(self):
        self.two_packages()
        graph = lint.Graph(self.root, self.cache)
        key = next(key for key, module in graph.modules.items() if module.name == "Base")
        compiled, started = [], threading.Barrier(2)

        def compile_swift(checker, module, files, includes, output):
            Path(output, "Base.swiftmodule").touch()
            time.sleep(0.2)
            compiled.append(output)
            return {"state": "passed", "flags": ["-I" + output]}

        def check(_):
            checker = lint.Checker(graph, FakeToolchain("x86_64"), self.cache)
            started.wait()
            result = checker.check(key)
            return result, os.listdir(result["flags"][0][2:])

        with unittest.mock.patch.object(lint.Checker, "compile_swift", compile_swift), concurrent.futures.ThreadPoolExecutor(2) as pool:
            results = list(pool.map(check, range(2)))
        self.assertEqual(len(compiled), 1)
        self.assertEqual(results[0], results[1])
        self.assertIn("Base.swiftmodule", results[0][1])

    def test_native_module_cache_is_scoped_to_each_checkout(self):
        with unittest.mock.patch.object(FakeToolchain, "clang", "true"):
            for name in ("first", "second"):
                self.write(f"{name}/tools/.keep", "")
                self.package("Rules", [target("Rules", {"byName": ["Native", None]}),
                                       target("Native", kind="system"), target("Pure")], folder=f"{name}/packages")
                for target_name in ("Rules", "Native"):
                    os.remove(os.path.join(self.root, name, f"packages/Rules/Sources/{target_name}/File.swift"))
                self.write(f"{name}/packages/Rules/Sources/Rules/Rules.c", "")
                self.write(f"{name}/packages/Rules/Sources/Rules/include/Rules.h", "")
                self.write(f"{name}/packages/Rules/Sources/Native/Native.h", "")

            def run(name):
                code, output = self.run_lint("--root", os.path.join(self.root, name), "--json")
                self.assertEqual(code, 0, output)
                self.assertEqual(json.loads(output)["packages"]["Rules"]["Rules"]["state"], "passed")

            def stored(module):
                return sorted(Path(self.cache, "modules").glob(f"{module}-*/result.json"))

            run("first")
            run("second")
            for module in ("Rules", "Native"):
                self.assertEqual(len(stored(module)), 2)
                folders = set()
                for result in stored(module):
                    flags = json.loads(result.read_text())["flags"]
                    folder = flags[-1][2:]
                    self.assertTrue(os.path.isdir(folder))
                    self.assertIn(folder, (result.parent / "module.modulemap").read_text())
                    folders.add(folder)
                suffix = "Rules/include" if module == "Rules" else "Native"
                self.assertEqual(folders, {os.path.join(self.root, name, "packages/Rules/Sources", suffix)
                                           for name in ("first", "second")})
            self.assertEqual(len(stored("Pure")), 1)
            before = sorted(os.listdir(os.path.join(self.cache, "modules")))
            shutil.rmtree(os.path.join(self.root, "first"))
            run("second")
            self.assertEqual(sorted(os.listdir(os.path.join(self.cache, "modules"))), before)

    @unittest.skipUnless(os.name != "nt" and (shutil.which("clang") or shutil.which("cc")), "needs a native C compiler")
    def test_a_new_dependent_cannot_read_another_checkouts_header(self):
        compiler = shutil.which("clang")
        if not compiler:
            compiler = self.write("native-compiler", """#!/usr/bin/env python3
import os, sys
cc = %r
os.execv(cc, [cc, *(flag for flag in sys.argv[1:] if flag != "-fblocks")])
""" % shutil.which("cc"))
            os.chmod(compiler, 0o755)
        for checkout in ("first", "second"):
            names = ("Rules", "Good", "Wrong")
            self.package("Fixture", [target("Rules"), *(target(name, {"byName": ["Rules", None]}) for name in names[1:])], folder=f"{checkout}/packages")
            for name in names:
                os.remove(os.path.join(self.root, checkout, f"packages/Fixture/Sources/{name}/File.swift"))
            self.write(f"{checkout}/packages/Fixture/Sources/Rules/Rules.c", '#include "Rules.h"\n')
            self.write(f"{checkout}/packages/Fixture/Sources/Rules/include/Rules.h", "#define VALUE 1\n")
            for name, value in (("Good", 1), ("Wrong", 2)):
                self.write(f"{checkout}/packages/Fixture/Sources/{name}/Check.c", f'#include "Rules.h"\n#if VALUE != {value}\n#error wrong header\n#endif\n')
        with unittest.mock.patch.object(FakeToolchain, "clang", compiler):
            code, output = self.run_lint("--root", os.path.join(self.root, "first"), "Rules", "--json")
            self.assertEqual(code, 0, output)
            self.assertEqual(json.loads(output)["packages"]["Fixture"]["Rules"]["state"], "passed")
            self.write("first/packages/Fixture/Sources/Rules/include/Rules.h", "#define VALUE 2\n")
            self.write(f"second/{lint.BASELINE}", json.dumps({"total": 2, "modules": {"Fixture": ["Good", "Wrong"]}}))
            code, output = self.run_lint("--root", os.path.join(self.root, "second"), "--ci", "--json")
            results = json.loads(output)["packages"]["Fixture"]
            self.assertEqual(code, 1, output)
            self.assertEqual(results["Good"]["state"], "passed", output)
            self.assertEqual(results["Wrong"]["state"], "failed", output)

    def test_a_resolved_swift_include_path_is_part_of_the_cache_key(self):
        settings = [{"tool": "swift", "kind": {"headerSearchPath": {"_0": "headers"}}}]
        for checkout in ("first", "second"):
            self.package("Feature", [target("Feature", settings=settings)], folder=f"{checkout}/packages")
            self.write(f"{checkout}/packages/Feature/Sources/Feature/headers/Rules.h", "#define VALUE 1")
            code, output = self.run_lint("--root", os.path.join(self.root, checkout), "Feature", "--json")
            self.assertEqual(code, 0, output)
        arguments = list(Path(self.cache, "modules").glob("Feature-*/arguments"))
        self.assertEqual(len(arguments), 2)
        for checkout in ("first", "second"):
            path = "-I" + os.path.join(self.root, checkout, "packages/Feature/Sources/Feature/headers")
            self.assertTrue(any(path in [json.loads(line) for line in file.read_text().splitlines()] for file in arguments))

    def test_binary_header_locations_scope_their_cached_swift_users(self):
        for checkout in ("first", "second"):
            self.package("Wallet", [target("Library", kind="binary", path="Library.xcframework"),
                                    target("Wallet", {"byName": ["Library", None]})], folder=f"{checkout}/packages")
            self.write(f"{checkout}/{lint.ALLOW}", json.dumps({"linux_libraries": {"Wallet/Library": "native library"}}))
            self.write(f"{checkout}/packages/Wallet/Sources/Library/module.modulemap", "module Library {}")
            code, output = self.run_lint("--root", os.path.join(self.root, checkout), "Wallet", "--json")
            self.assertEqual(code, 0, output)
        arguments = sorted(Path(self.cache, "modules").glob("Wallet-*/arguments"))
        self.assertEqual(len(arguments), 2)
        for checkout in ("first", "second"):
            path = os.path.join(self.root, checkout, "packages/Wallet/Sources/Library/module.modulemap")
            self.assertTrue(any("-fmodule-map-file=" + path in [json.loads(line) for line in file.read_text().splitlines()]
                                for file in arguments))

    def test_manifest_view_preserves_string_literals(self):
        self.assertEqual(lint.view('let path = "os(Linux)"', "Linux"), 'let path = "os(Linux)"')

    def test_manifest_view_accepts_whitespace_in_os_condition(self):
        self.assertEqual(lint.view("#if os( macOS )\n#endif", "Linux"), "#if false\n#endif")

    def test_explicit_empty_sources_do_not_scan_target_directory(self):
        module = lint.Module("P", "/p", {"name": "T", "type": "regular", "path": "src", "sources": []}, {})
        with unittest.mock.patch("os.walk", return_value=[("/p/src", [], ["X.swift"])]):
            self.assertEqual(module.files(), [])

    def test_newest_toolchain_compares_versions_numerically(self):
        with unittest.mock.patch("glob.glob", return_value=["/swift-6.9-RELEASE", "/swift-6.10-RELEASE"]), \
             unittest.mock.patch("os.path.exists", return_value=True):
            self.assertEqual(self.originals[0].newest(None, "/swift-*"), os.path.realpath("/swift-6.10-RELEASE"))


if __name__ == "__main__":
    unittest.main()
