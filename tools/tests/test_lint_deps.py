import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(TOOLS))

import lint_deps
from lint_deps_manifest import Call, ManifestError, evaluate, mac_graph
from checkout_links import checkout_links, source_paths


def simple(name, deps=(), products=None, extra_targets="", sources_path=None, settings=""):
    rows = "".join(f'    ("{dep}", "../{dep}"),\n' for dep in deps)
    path = f', path: "{sources_path}"' if sources_path else ""
    return f'''// swift-tools-version:5.9
import PackageDescription

let deps: [(String, String)] = [
{rows}]

let package = Package(
    name: "{name}",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "{name}", targets: ["{name}"]),
    ],
    dependencies: deps.map {{ .package(name: $0.0, path: $0.1) }},
    targets: [
        .target(
            name: "{name}",
            dependencies: deps.map {{ .product(name: $0.0, package: $0.0, condition: nil) }}{path}{settings}),{extra_targets}
    ]
)
'''


class Repo:
    def __init__(self, test):
        temporary = tempfile.TemporaryDirectory()
        test.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "packages").mkdir()
        (self.root / "tools").mkdir()

    def package(self, name, manifest, sources=None, loom=False):
        directory = self.root / "packages" / name
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "Package.swift").write_text(manifest)
        for relative, text in (sources or {f"Sources/{name}/{name}.swift": "import Foundation\n"}).items():
            path = directory / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        if loom:
            folder = directory / "Sources" / name / "Loom"
            folder.mkdir(parents=True, exist_ok=True)
            (folder / f"{name.lower()}.loom").write_text("screen {}\n")
        return directory

    def swift(self, name, *imports, extra=""):
        return {f"Sources/{name}/{name}.swift": "".join(f"import {module}\n" for module in imports) + extra}

    def write(self, relative, data):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(data) if not isinstance(data, str) else data)

    def analyze(self):
        return lint_deps.analyze(str(self.root))

    def run(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = lint_deps.main(["--root", str(self.root), *args])
        return code, out.getvalue()


def found(result, rule):
    return lint_deps.flatten(result["found"][rule])


class ManifestTests(unittest.TestCase):
    def test_deps_tuples_feed_package_and_target_dependencies(self):
        text = simple("Feature", ["SharedCore", "TelegramUtils"])
        env = evaluate(text)
        package = env["package"]
        self.assertIsInstance(package, Call)
        target = package.arg("targets").values()[0]
        names = [dep.arg("name") for dep in target.arg("dependencies").values()]
        self.assertEqual(names, ["SharedCore", "TelegramUtils"])
        origins = [elem.origin for elem in target.arg("dependencies").elems]
        self.assertEqual([text[a:b] for a, b in origins], ['("SharedCore", "../SharedCore")', '("TelegramUtils", "../TelegramUtils")'])
        refs = [dep.arg("path") for dep in package.arg("dependencies").values()]
        self.assertEqual(refs, ["../SharedCore", "../TelegramUtils"])

    def test_environment_switches_take_the_unset_branch(self):
        env = evaluate('''import PackageDescription
import Foundation
let lab = ProcessInfo.processInfo.environment["LAB"]
let extra: [Target.Dependency] = lab == nil ? [] : [.product(name: "Lab", package: "Lab")]
let flags: [SwiftSetting] = ProcessInfo.processInfo.environment["BENCH"] == "1" ? [.define("BENCH")] : []
let more: [Package.Dependency] = lab.map { [.package(name: "Lab", path: $0)] } ?? []
var list: [Target.Dependency] = ["A"]
list += ["B"]
let package = Package(name: "X", targets: [.target(name: "X", dependencies: list + extra, swiftSettings: flags)])
''')
        self.assertEqual(env["extra"].values(), [])
        self.assertEqual(env["flags"].values(), [])
        self.assertEqual(env["more"].values(), [])
        target = env["package"].arg("targets").values()[0]
        self.assertEqual(target.arg("dependencies").values(), ["A", "B"])

    def test_targets_assigned_to_the_package_replace_its_own(self):
        package = evaluate('let package = Package(name: "X", targets: [.target(name: "Old")])\npackage.targets = [.target(name: "A"), .target(name: "B")]\n')["package"]
        self.assertEqual([target.arg("name") for target in package.arg("targets").values()], ["A", "B"])

    def test_a_target_removed_by_name_is_gone(self):
        package = evaluate('let package = Package(name: "X", targets: [.target(name: "A"), .target(name: "B")])\npackage.targets.removeAll { $0.name == "A" }\n')["package"]
        self.assertEqual([target.arg("name") for target in package.arg("targets").values()], ["B"])

    def test_unsupported_statements_are_errors(self):
        for text in ('for target in package.targets { target.dependencies.append("X") }\n',
                     '#if canImport(Foundation)\nlet x = 1\n#endif\n',
                     '#if os(macOS)\nlet x = 1\n',
                     'func f() {}\n',
                     'package.targets = []\n',
                     'var deps: [Target.Dependency] = []\nprint(deps)\n'):
            with self.subTest(text=text), self.assertRaises(ManifestError):
                evaluate(text)

    def test_portable_package_mutations_are_checked_only_in_reachable_branches(self):
        manifest = '''let package = Package(name: "Loom", targets: [.target(name: "Desktop")])
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
if portableOnly {
    package.targets = package.targets.filter { portableTargets.contains($0.name) }
    package.targets.append(.testTarget(name: "PortableTests"))
    package.products = package.products.filter { portableTargets.contains($0.name) }
}
'''
        targets = evaluate(manifest)["package"].arg("targets").values()
        self.assertEqual([target.arg("name") for target in targets], ["Desktop"])
        for condition in ("true", "unknown"):
            for mutation in ("package.targets = []", "package.products = []", 'package.targets.append(.target(name: "X"))'):
                with self.subTest(condition=condition, mutation=mutation), self.assertRaises(ManifestError):
                    evaluate(f"if {condition} {{ {mutation} }}")

    def test_the_mac_graph_leaves_out_the_portable_blocks(self):
        flag = '#if os(macOS)\nlet portableOnly = Context.environment["LOOM_PORTABLE"] == "1"\n#else\nlet portableOnly = true\n#endif\n'
        portable, mac = '.target(name: "A{}")', '.target(name: "B", dependencies: [{ "C" }()])'
        for text in (f"if portableOnly {{\n{portable}\n}} else {{\n{mac}\n}}\n", f"if !portableOnly {{\n{mac}\n}} else {{\n{portable}\n}}\n",
                     f"if portableOnly {{\n{portable}\n}}\n{mac}\n"):
            with self.subTest(text=text):
                result = mac_graph(flag + text)
                self.assertNotIn(portable, result)
                self.assertIn(mac, result)
                self.assertEqual(len(result), len(flag + text))
        self.assertEqual(mac_graph(f"if portableOnly {{ {portable} }}"), f"if portableOnly {{ {portable} }}")

    def test_os_conditions_keep_the_macos_branch(self):
        env = evaluate('''let first = "kept"
#if !os(macOS)
package.targets = []
let other = "linux"
#elseif os(Windows)
let other = "windows"
#else
let other = "mac"
#endif
#if os(macOS)
let last = "kept"
#endif
''')
        self.assertEqual(env["first"], "kept")
        self.assertEqual(env["other"], "mac")
        self.assertEqual(env["last"], "kept")

    def test_arch_conditions_keep_the_branch_of_an_arm_mac(self):
        env = evaluate('''#if arch(arm64)
let processor = "arm64"
#else
let processor = "x64"
#endif
''')
        self.assertEqual(env["processor"], "arm64")

    def test_manifest_directives_inside_block_comments_are_ignored(self):
        env = evaluate('''/* example
/* nested */
#if DEBUG
*/
#if os(Linux)
let π = 3
#else
let name = "mac"
#endif
''')
        self.assertEqual(env["name"], "mac")

    def test_manifest_directives_inside_multiline_strings_are_literal(self):
        for hashes in ("", "##"):
            with self.subTest(hashes=hashes):
                literal = '"""\n#if os(Linux)\nexample\n#endif\n"""'
                env = evaluate(f'let sample = {hashes}{literal}{hashes}\n')
                self.assertEqual(env["sample"], "\n#if os(Linux)\nexample\n#endif\n")

    def test_trailing_comments_on_os_conditions(self):
        env = evaluate('''#if !os(macOS) // other platforms
let name = "other"
#elseif os(macOS) // desktop
let name = "mac"
#endif
''')
        self.assertEqual(env["name"], "mac")
        with self.assertRaises(ManifestError):
            evaluate("#if os(macOS) && DEBUG // unsupported\n#endif\n")

    def test_os_conditions_joined_by_or_and_and(self):
        env = evaluate('''#if os(Linux) || os(Windows)
let name = "other"
#elseif !os(Linux) && !os(Windows)
let name = "mac"
#endif
#if os(Windows) || os(macOS)
let either = "kept"
#endif
''')
        self.assertEqual(env["name"], "mac")
        self.assertEqual(env["either"], "kept")

    def test_qualified_calls_and_raw_strings(self):
        env = evaluate('''let flag = #"-I\\(root)"#
let other = Target.Dependency.product(name: "Other", package: "Other")
let package = Package(name: "P", dependencies: [Package.Dependency.package(name: "Other", path: "../Other")],
    targets: [.target(name: "P", dependencies: [other])])
''')
        self.assertEqual(env["flag"], "-I\\(root)")
        target = env["package"].arg("targets").values()[0]
        self.assertEqual(target.arg("dependencies").values()[0].arg("name"), "Other")
        self.assertEqual(env["package"].arg("dependencies").values()[0].arg("path"), "../Other")

    def test_common_arrays_and_string_concatenation(self):
        env = evaluate('''let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]
let root = "../" + "X"
let package = Package(name: "P", dependencies: [.package(name: "X", path: root)], targets: [
    .target(name: "P", dependencies: common + [.product(name: "X", package: "X")]) /* comment */,
])
''')
        target = env["package"].arg("targets").values()[0]
        self.assertEqual([d.arg("name") for d in target.arg("dependencies").values()], ["SharedCore", "X"])
        self.assertEqual(env["package"].arg("dependencies").values()[0].arg("path"), "../X")


class RuleTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo(self)

    def core(self, members=("LoomNative",)):
        repo = self.repo
        for member in members:
            repo.package(member, simple(member), repo.swift(member, "Foundation"))
        manifest = simple("SharedCore", list(members)).replace(
            "deps.map { .package(name: $0.0, path: $0.1) }",
            'deps.map { .package(name: $0.0, path: $0.1) } + [.package(name: "TelegramCore", path: "../../submodules/TelegramCore")]').replace(
            "deps.map { .product(name: $0.0, package: $0.0, condition: nil) }",
            'deps.map { .product(name: $0.0, package: $0.0, condition: nil) } + [.product(name: "TelegramCore", package: "TelegramCore")]')
        repo.package("SharedCore", manifest, repo.swift("SharedCore", "Foundation"))

    def test_local_plugin_name_and_external_plugin_keep_package_checks(self):
        self.repo.package("Bridge", '''let package = Package(name: "Bridge",
    dependencies: [.package(path: "../Tools"), .package(path: "../BuildRust")],
    targets: [
        .plugin(name: "BuildRust", capability: .buildTool()),
        .target(name: "Bridge", plugins: ["BuildRust", .plugin(name: "Plans", package: "Tools")])
    ])
''')
        result = self.repo.analyze()
        self.assertEqual(result["graph"].errors, [])
        self.assertIn(("Bridge (package)", "BuildRust"), found(result, "unused"))
        self.assertNotIn(("Bridge (package)", "Tools"), found(result, "unused"))

    def test_a_nonliteral_plugin_is_still_reported(self):
        self.repo.package("Bridge", simple("Bridge", settings=", plugins: [unknown]"))
        self.assertIn("plugin of Bridge", " ".join(self.repo.analyze()["graph"].errors))

    def test_unused_declared_dependency(self):
        repo = self.repo
        repo.package("Lib", simple("Lib"), repo.swift("Lib"))
        repo.package("Feature", simple("Feature", ["Lib"]), repo.swift("Feature", "Foundation"))
        self.assertIn(("Feature", "Lib"), found(repo.analyze(), "unused"))

    def test_small_packages_need_a_reason_once_the_baseline_tracks_them(self):
        repo = self.repo
        repo.package("Feature", simple("Feature"), repo.swift("Feature", "Foundation"))
        self.assertIn(("Feature", lint_deps.SMALL_PACKAGE), found(repo.analyze(), "small_package"))
        code, out = repo.run("--ci")
        self.assertEqual(code, 0, out)
        repo.write(lint_deps.BASELINE, {"small_package": {}})
        code, out = repo.run("--ci")
        self.assertEqual(code, 1, out)
        self.assertIn("[small_package] packages/Feature", out)
        repo.write(lint_deps.ALLOW, {"Feature -> small package": "kept apart for the share extension"})
        code, out = repo.run("--update-baseline")
        self.assertEqual(code, 0, out)
        code, out = repo.run("--ci")
        self.assertEqual(code, 0, out)
        self.assertNotIn("stale entries", out)

    def test_reexported_module_counts_as_use(self):
        repo = self.repo
        repo.package("Inner", simple("Inner"), repo.swift("Inner"))
        repo.package("Outer", simple("Outer", ["Inner"]), {"Sources/Outer/Outer.swift": "@_exported import Inner\n"})
        repo.package("Feature", simple("Feature", ["Outer", "Inner"]), repo.swift("Feature", "Inner"))
        result = repo.analyze()
        self.assertNotIn(("Feature", "Outer"), found(result, "unused"))
        self.assertNotIn(("Feature", "Inner"), found(result, "unused"))

    def test_shared_core_is_an_umbrella(self):
        self.core()
        repo = self.repo
        repo.package("Feature", simple("Feature", ["SharedCore"]), repo.swift("Feature", "LoomNative", "TelegramCore"))
        result = repo.analyze()
        self.assertNotIn(("Feature", "SharedCore"), found(result, "unused"))
        self.assertFalse([pair for pair in found(result, "undeclared") if pair[0] == "Feature"])
        self.assertFalse([pair for pair in found(result, "unused") if pair[0] == "SharedCore"])

    def test_undeclared_import_reachable_through_another_dependency(self):
        repo = self.repo
        repo.package("Base", simple("Base"), repo.swift("Base"))
        repo.package("Mid", simple("Mid", ["Base"]), repo.swift("Mid", "Base"))
        repo.package("Feature", simple("Feature", ["Mid"]), repo.swift("Feature", "Mid", "Base"))
        result = repo.analyze()
        self.assertIn(("Feature", "Base"), found(result, "undeclared"))
        self.assertTrue(result["details"][("undeclared", "Feature", "Base")]["transitive"])
        self.assertEqual(result["details"][("undeclared", "Feature", "Base")]["file"],
                         "packages/Feature/Sources/Feature/Feature.swift")

    def test_undeclared_member_suggests_shared_core(self):
        self.core()
        repo = self.repo
        repo.package("Lib", simple("Lib", ["SharedCore"]), repo.swift("Lib", "LoomNative"))
        repo.package("Feature", simple("Feature", ["Lib"]), repo.swift("Feature", "Lib", "LoomNative"))
        result = repo.analyze()
        self.assertEqual(result["details"][("undeclared", "Feature", "LoomNative")]["suggest"], "SharedCore")

    def test_conditional_imports(self):
        repo = self.repo
        repo.package("Lib", simple("Lib"), repo.swift("Lib"))
        repo.package("LibShare", simple("LibShare", settings=', swiftSettings: [.define("SHARE")]'), repo.swift("LibShare"))
        source = "#if SHARE\nimport LibShare\n#else\nimport Lib\n#endif\n#if canImport(Optional)\nimport Optional\n#endif\n"
        repo.package("Feature", simple("Feature", ["Lib"]), {"Sources/Feature/Feature.swift": source})
        repo.package("Optional", simple("Optional"), repo.swift("Optional"))
        result = repo.analyze()
        self.assertFalse([pair for pair in found(result, "undeclared") if pair[0] == "Feature"])
        self.assertNotIn(("Feature", "Lib"), found(result, "unused"))

    def test_known_elseif_exhausts_unknown_condition(self):
        repo = self.repo
        for name in ("DebugLib", "MacLib", "Other"):
            repo.package(name, simple(name), repo.swift(name))
        source = """#if CUSTOM
import DebugLib
#elseif os(macOS)
import MacLib
#else
import Other
#endif
"""
        repo.package("Feature", simple("Feature", ["DebugLib", "MacLib"]), {"Sources/Feature/Feature.swift": source})
        result = repo.analyze()
        self.assertNotIn(("Feature", "Other"), found(result, "undeclared"))
        self.assertFalse(found(result, "unused"))

    def test_screen_to_screen_is_baselined(self):
        repo = self.repo
        repo.package("BarUI", simple("BarUI"), repo.swift("BarUI"), loom=True)
        repo.package("FooUI", simple("FooUI", ["BarUI"]), repo.swift("FooUI", "BarUI"), loom=True)
        repo.package("InputView", simple("InputView"), repo.swift("InputView"), loom=True)
        repo.package("BazUI", simple("BazUI", ["InputView"]), repo.swift("BazUI", "InputView"), loom=True)
        result = repo.analyze()
        self.assertEqual({pair for pair in found(result, "screen_to_screen")}, {("FooUI", "BarUI")})
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("[screen_to_screen]", out)
        repo.run("--update-baseline", "--accept-new")
        code, out = repo.run("--ci")
        self.assertEqual(code, 0, out)

    def test_hub_taking_a_feature_dependency(self):
        repo = self.repo
        repo.package("Feature", simple("Feature"), repo.swift("Feature"))
        repo.package("Strings", simple("Strings"), repo.swift("Strings"))
        repo.package("TelegramUtils", simple("TelegramUtils", ["Feature", "Strings"]), repo.swift("TelegramUtils", "Feature", "Strings"))
        self.assertEqual(found(repo.analyze(), "hub_feature"), {("TelegramUtils", "Feature")})

    def test_telegram_rust_is_a_foundation_dependency_of_hubs(self):
        repo = self.repo
        repo.package("InputDataUI", simple("InputDataUI"))
        repo.package("TelegramRust", simple("TelegramRust", ["InputDataUI"]), repo.swift("TelegramRust", "InputDataUI"))
        repo.package("InAppSettings", simple("InAppSettings", ["TelegramRust"]), repo.swift("InAppSettings", "TelegramRust"))
        result = repo.analyze()
        self.assertEqual(found(result, "hub_feature"), set())
        self.assertEqual(found(result, "foundation_ui"), {("TelegramRust", "InputDataUI")})

    def test_foundation_and_xpc_packages_must_not_pull_in_ui(self):
        self.core(("LoomAppKit",))
        repo = self.repo
        repo.package("LoomNative", simple("LoomNative", ["LoomAppKit"]),
                     repo.swift("LoomNative", extra="@_exported import LoomAppKit\n"))
        repo.package("Colors", simple("Colors"), repo.swift("Colors"))
        repo.package("FoundationUtils", simple("FoundationUtils", ["SharedCore", "Colors"]), repo.swift("FoundationUtils", "LoomAppKit", "Colors"))
        repo.package("ThingXPC", simple("ThingXPC", ["LoomNative"]), repo.swift("ThingXPC", "LoomNative"))
        result = repo.analyze()
        self.assertEqual(found(result, "foundation_ui"), {("FoundationUtils", "SharedCore")})
        self.assertEqual(found(result, "xpc_ui"), {("ThingXPC", "LoomNative")})

    def test_share_products_are_for_share_targets(self):
        repo = self.repo
        repo.package("ThemeShare", simple("ThemeShare"), repo.swift("ThemeShare"))
        repo.package("Feature", simple("Feature", ["ThemeShare"]), repo.swift("Feature", "ThemeShare"))
        repo.package("FeatureShare", simple("FeatureShare", ["ThemeShare"]), repo.swift("FeatureShare", "ThemeShare"))
        self.assertEqual(found(repo.analyze(), "share_product"), {("Feature", "ThemeShare")})

    def test_app_target_must_not_link_share_products(self):
        repo = self.repo
        repo.package("Lib", simple("Lib"), repo.swift("Lib"))
        project = """
\t\tAAAAAAAAAAAAAAAAAAAAAAA1 /* ThemeShare */ = {
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tproductName = ThemeShare;
\t\t};
\t\tBBBBBBBBBBBBBBBBBBBBBBB1 /* Telegram */ = {
\t\t\tisa = PBXNativeTarget;
\t\t\tname = Telegram;
\t\t\tpackageProductDependencies = (
\t\t\t\tAAAAAAAAAAAAAAAAAAAAAAA1 /* ThemeShare */,
\t\t\t);
\t\t};
\t\tBBBBBBBBBBBBBBBBBBBBBBB2 /* TelegramShare */ = {
\t\t\tisa = PBXNativeTarget;
\t\t\tname = TelegramShare;
\t\t\tpackageProductDependencies = (
\t\t\t\tAAAAAAAAAAAAAAAAAAAAAAA1 /* ThemeShare */,
\t\t\t);
\t\t};
"""
        repo.write("Telegram.xcodeproj/project.pbxproj", project)
        self.assertEqual(found(repo.analyze(), "share_product"), {("Telegram.xcodeproj:Telegram", "ThemeShare")})

    def test_project_names_only_sources_that_exist_and_the_share_extension_imports_what_it_links(self):
        repo = self.repo
        repo.package("Base", simple("Base"), repo.swift("Base"))
        repo.package("Lib", simple("Lib", ["Base"]), repo.swift("Lib", "Base"))
        repo.package("Wiring", simple("Wiring"), repo.swift("Wiring"))
        repo.write(lint_deps.BASELINE, {"edges": {"Lib": ["Base"]}})
        repo.write("Telegram.xcodeproj/project.pbxproj", """{
        objects = {
            G1 = { isa = PBXGroup; children = (G2, ); path = "Telegram-Mac"; sourceTree = "<group>"; };
            G2 = { isa = PBXGroup; children = (F1, F2, ); path = account; sourceTree = "<group>"; };
            F1 = { isa = PBXFileReference; path = Account.swift; sourceTree = "<group>"; };
            F2 = { isa = PBXFileReference; path = Gone.swift; sourceTree = "<group>"; };
            B1 = { isa = PBXBuildFile; fileRef = F1; };
            S1 = { isa = PBXSourcesBuildPhase; files = (B1, ); };
\t\tAAAAAAAAAAAAAAAAAAAAAAA1 /* Lib */ = {
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tproductName = Lib;
\t\t};
\t\tBBBBBBBBBBBBBBBBBBBBBBB1 /* TelegramShare */ = {
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildPhases = (S1, );
\t\t\tname = TelegramShare;
\t\t\tpackageProductDependencies = (
\t\t\t\tAAAAAAAAAAAAAAAAAAAAAAA1 /* Lib */,
\t\t\t);
\t\t};
        }; }""")
        source = "Telegram-Mac/account/Account.swift"
        repo.write(source, "import Foundation\nimport Base\n#if !SHARE\nimport Wiring\n#endif\n")
        self.assertEqual(found(repo.analyze(), "missing_source"), {("Telegram.xcodeproj", "Telegram-Mac/account/Gone.swift")})
        self.assertEqual(found(repo.analyze(), "share_import"), set())
        repo.write("Telegram-Mac/account/Gone.swift", "")
        self.assertEqual(repo.run("--ci")[0], 0)
        repo.write(source, "import Lib\nimport Wiring\n")
        code, output = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("doesn't link Wiring", output)

    def test_sources_linked_from_submodules_skip_the_unused_check(self):
        repo = self.repo
        repo.package("Lib", simple("Lib"), repo.swift("Lib"))
        directory = repo.package("Feature", simple("Feature", ["Lib"]), repo.swift("Feature", "Foundation"))
        try:
            (directory / "Sources/Feature/Linked.swift").symlink_to(repo.root / "submodules/missing/Linked.swift")
        except OSError as error:
            if getattr(error, "winerror", None) != 1314:
                raise
            self.skipTest("Windows denied permission to create a native symlink")
        self.assertNotIn(("Feature", "Lib"), found(repo.analyze(), "unused"))

    def test_package_cycles(self):
        repo = self.repo
        repo.package("A", simple("A", ["B"]), repo.swift("A", "B"))
        repo.package("B", simple("B", ["A"]), repo.swift("B", "A"))
        self.assertEqual(found(repo.analyze(), "cycle"), {("A", "A -> B -> A")})

    def test_shared_core_member_declared_directly(self):
        self.core()
        repo = self.repo
        repo.package("Feature", simple("Feature", ["SharedCore", "LoomNative"]), repo.swift("Feature", "LoomNative"))
        result = repo.analyze()
        self.assertEqual(found(result, "core_member"), {("Feature", "LoomNative")})
        self.assertTrue(result["details"][("core_member", "Feature", "LoomNative")]["redundant"])

    def test_packages_below_shared_core_declare_its_members_directly(self):
        self.core()
        repo = self.repo
        repo.package("Below", simple("Below", ["LoomNative"]), repo.swift("Below", "LoomNative"))
        graph = lint_deps.Graph(repo.root)
        self.assertEqual("Below" in lint_deps.packages_below(graph, "SharedCore"), False)
        self.assertEqual(found(repo.analyze(), "core_member"), {("Below", "LoomNative")})
        repo.package("LoomNative", simple("LoomNative", ["Below"]), repo.swift("LoomNative"))
        self.assertIn("Below", lint_deps.packages_below(lint_deps.Graph(repo.root), "SharedCore"))
        self.assertEqual(found(repo.analyze(), "core_member"), set())

    def test_dependencies_of_other_systems_are_not_inside_shared_core(self):
        self.core()
        repo = self.repo
        repo.package("Pixels", simple("Pixels"), repo.swift("Pixels"))
        repo.package("Feature", simple("Feature", ["Pixels"]), repo.swift("Feature", "Pixels"))
        linux = simple("LoomNative", ["Pixels"]).replace("condition: nil", "condition: .when(platforms: [.linux])")
        self.assertIn(".linux", linux)
        repo.package("LoomNative", linux, repo.swift("LoomNative", "Pixels"))
        self.assertNotIn("Pixels", lint_deps.Graph(repo.root).closure("SharedCore"))
        repo.package("LoomNative", simple("LoomNative", ["Pixels"]), repo.swift("LoomNative", "Pixels"))
        self.assertIn("Pixels", lint_deps.Graph(repo.root).closure("SharedCore"))

    def test_duplicate_declarations(self):
        repo = self.repo
        repo.package("Lib", simple("Lib"), repo.swift("Lib"))
        repo.package("Feature", simple("Feature", ["Lib", "Lib"]), repo.swift("Feature", "Lib"))
        self.assertIn(("Feature", "Lib"), found(repo.analyze(), "duplicate"))

    def test_a_root_without_a_packages_folder_is_reported_without_a_traceback(self):
        repo = Repo(self)
        (repo.root / "packages").rmdir()
        for make in (lambda: None, lambda: (repo.root / "packages").write_text("", encoding="utf-8")):
            make()
            for args in (("--ci",), ("--update-baseline",), ("--fix-unused",)):
                with self.subTest(args=args):
                    code, out = repo.run(*args)
                    self.assertEqual(code, 1)
                    self.assertEqual(out, "error: packages is not a folder; --root must be a checkout of this repository\n")
        self.assertEqual(sorted(os.listdir(repo.root)), ["packages", "tools"])
        self.assertEqual(os.listdir(repo.root / "tools"), [])


class LottieIsolationTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo(self)
        self.xpc = self.repo.package("TelegramXPC", '''
let package = Package(name: "TelegramXPC", products: [
    .library(name: "TLottie", targets: ["TLottie"]),
    .library(name: "LottieRenderXPC", targets: ["LottieRenderXPC"]),
    .library(name: "LottieRenderServer", targets: ["LottieRenderServer"])
], targets: [
    .target(name: "TLottie", linkerSettings: [.linkedLibrary("tlottie")]),
    .target(name: "LottieRenderCore"),
    .target(name: "LottieRenderXPC", dependencies: ["LottieRenderCore"]),
    .target(name: "LottieRenderServer", dependencies: ["LottieRenderXPC", "TLottie"]),
    .testTarget(name: "LottieRenderXPCTests", dependencies: ["TLottie"])
])
''')

    def project(self, app="LottieRenderXPC", share="LottieRenderXPC"):
        blocks = []
        for index, (target, product) in enumerate([
            ("Telegram", app), ("TelegramShare", share), ("LottieRenderService", "LottieRenderServer")
        ]):
            ref = f"A{index:023X}"
            blocks.append(f"""
\t\t{ref} /* {product} */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tproductName = {product};
\t\t}};
\t\tB{index:023X} /* {target} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tname = {target};
\t\t\tpackageProductDependencies = ({ref} /* {product} */,);
\t\t}};
""")
        self.repo.write("Telegram.xcodeproj/project.pbxproj", "".join(blocks))

    def test_clients_and_embedded_service_are_separate_roots(self):
        self.project()
        code, output = self.repo.run("--ci")
        self.assertEqual(code, 0, output)

    def test_direct_engine_link_fails_for_each_host(self):
        for slot, host in [("app", "Telegram"), ("share", "TelegramShare")]:
            with self.subTest(host=host):
                self.project(**{slot: "TLottie"})
                code, output = self.repo.run("--ci")
                self.assertEqual(code, 1, output)
                self.assertIn(f"{host} -> TLottie", output)
                self.assertNotIn("LottieRenderService ->", output)

    def test_product_alias_and_transitive_server_link_report_the_chain(self):
        self.repo.package("Feature", '''
let package = Package(name: "Feature",
    products: [.library(name: "FeatureKit", targets: ["Feature"])],
    dependencies: [.package(path: "../TelegramXPC")],
    targets: [.target(name: "Feature", dependencies: [
        .product(name: "LottieRenderServer", package: "TelegramXPC")
    ])])
''', self.repo.swift("Feature", "LottieRenderServer"))
        self.project(share="FeatureKit")
        self.repo.write(lint_deps.BASELINE, {"edges": {"Feature": ["LottieRenderServer"]}})
        code, output = self.repo.run("--ci", "--json")
        self.assertEqual(code, 1, output)
        rules = json.loads(output)["rules"]
        self.assertEqual([name for name, rule in rules.items() if rule["new"]], ["lottie_isolation"])
        self.assertIn("TelegramShare -> FeatureKit -> Feature -> LottieRenderServer -> TLottie",
                      rules["lottie_isolation"]["new"][0]["message"])

    def test_client_cannot_pull_in_the_engine_even_if_baselined(self):
        self.project()
        manifest = self.xpc / "Package.swift"
        manifest.write_text(manifest.read_text().replace('dependencies: ["LottieRenderCore"]',
                                                         'dependencies: ["LottieRenderCore", "TLottie"]'))
        self.repo.write(lint_deps.BASELINE, {"lottie_isolation": {"Telegram": ["TLottie"], "TelegramShare": ["TLottie"]}})
        code, output = self.repo.run("--ci")
        self.assertEqual(code, 1, output)
        self.assertIn("Telegram -> LottieRenderXPC -> TLottie", output)
        self.assertIn("TelegramShare -> LottieRenderXPC -> TLottie", output)

    def test_native_library_link_in_client_fails(self):
        self.repo.package("Client", '''
let package = Package(name: "Client", products: [.library(name: "Client", targets: ["Client"])],
    targets: [.target(name: "Client", linkerSettings: [.linkedLibrary("tlottie")])])
''')
        self.project(app="Client")
        code, output = self.repo.run("--ci")
        self.assertEqual(code, 1, output)
        self.assertIn("Telegram -> Client -> libtlottie", output)


class NewEdgeTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo(self)
        repo = self.repo
        repo.package("TelegramTheme", simple("TelegramTheme"), repo.swift("TelegramTheme"))
        repo.package("Lib", simple("Lib"), repo.swift("Lib"))
        repo.package("Other", simple("Other"), repo.swift("Other"))
        repo.package("Wrapper", simple("Wrapper", ["Other"]), repo.swift("Wrapper", "Other"))
        repo.package("Feature", simple("Feature", ["Lib"]), repo.swift("Feature", "Lib"))
        repo.run("--update-baseline", "--accept-new")

    def add_dependency(self, dep, imports):
        self.repo.package("Feature", simple("Feature", ["Lib", dep]), self.repo.swift("Feature", "Lib", *imports))

    def test_new_edge_needs_a_reason(self):
        self.add_dependency("Other", ["Other"])
        code, out = self.repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn('"Feature -> Other": "<one-line reason>"', out)
        self.repo.write(lint_deps.ALLOW, {"Feature -> Other": "Feature shows Other's badge"})
        code, out = self.repo.run("--ci")
        self.assertEqual(code, 0, out)

    def test_allow_entries_need_a_reason(self):
        self.add_dependency("Other", ["Other"])
        self.repo.write(lint_deps.ALLOW, {"Feature -> Other": " "})
        code, out = self.repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("needs a one-line reason", out)

    def test_hub_edges_are_exempt(self):
        self.add_dependency("TelegramTheme", ["TelegramTheme"])
        code, out = self.repo.run("--ci")
        self.assertEqual(code, 0, out)

    def test_edges_already_reachable_are_exempt(self):
        self.add_dependency("Wrapper", ["Wrapper"])
        self.repo.package("Feature", simple("Feature", ["Lib", "Wrapper"]), self.repo.swift("Feature", "Lib", "Wrapper"))
        self.repo.run("--update-baseline", "--accept-new")
        self.repo.package("Feature", simple("Feature", ["Lib", "Wrapper", "Other"]), self.repo.swift("Feature", "Lib", "Wrapper", "Other"))
        code, out = self.repo.run("--ci")
        self.assertEqual(code, 0, out)

    def test_update_baseline_never_accepts_new_violations_by_itself(self):
        self.add_dependency("Other", ["Other"])
        self.repo.run("--update-baseline")
        code, out = self.repo.run("--ci")
        self.assertEqual(code, 1)
        self.repo.package("Feature", simple("Feature", ["Lib"]), self.repo.swift("Feature", "Lib"))
        self.repo.write(lint_deps.ALLOW, {"Feature -> Gone": "removed since"})
        self.repo.run("--update-baseline")
        self.assertEqual(json.loads((self.repo.root / lint_deps.ALLOW).read_text()), {})

    def test_json_report(self):
        self.add_dependency("Other", [])
        code, out = self.repo.run("--json")
        self.assertEqual(code, 1)
        report = json.loads(out)
        self.assertEqual(report["rules"]["unused"]["new"][0]["item"], "Other")
        self.assertEqual(report["rules"]["new_edge"]["new"][0]["source"], "Feature")


class GitLinkTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo(self)
        self.repo.package("Lib", simple("Lib"))
        self.repo.package("Other", simple("Other"))
        self.directory = self.repo.package("Feature", simple("Feature", ["Lib", "Other"]))
        self.git("init", "-q")

    def git(self, *args, data=None):
        return subprocess.check_output(["git", "-c", "core.symlinks=false", *args], cwd=self.repo.root, input=data)

    def checkout_link(self, destination, name="Linked.swift"):
        path = f"packages/Feature/Sources/Feature/{name}"
        blob = self.git("hash-object", "-w", "--stdin", data=destination.encode()).decode().strip()
        self.git("update-index", "--add", "--cacheinfo", "120000", blob, path)
        self.git("checkout-index", "--", path)
        self.assertFalse((self.repo.root / path).is_symlink())
        return path

    def test_imports_and_line_count_use_the_linked_source(self):
        self.repo.write("packages/Feature/Sources/Shared/A file.swift", "import Lib\nstruct Item {}\n")
        path = self.checkout_link("../Shared/A file.swift")
        result = self.repo.analyze()
        self.assertEqual(found(result, "unused"), {("Feature", "Other")})
        self.assertEqual(result["graph"].targets["Feature"].imports["Lib"]["file"], path)
        size = result["details"][("small_package", "Feature", lint_deps.SMALL_PACKAGE)]
        self.assertEqual(size["lines"], 3)
        code, out = self.repo.run("--fix-unused")
        self.assertEqual(code, 0, out)
        self.assertEqual((self.directory / "Package.swift").read_text(), simple("Feature", ["Lib"]))

    def test_exact_materialized_copy_is_an_ordinary_source(self):
        source = "packages/Feature/Sources/Shared/A file.swift"
        self.repo.write(source, "import Lib\nstruct Item {}\n")
        path = self.checkout_link("../Shared/A file.swift")
        (self.repo.root / path).write_bytes((self.repo.root / source).read_bytes())
        links = checkout_links(self.repo.root, include_submodules=True)
        with self.assertRaisesRegex(ValueError, "cannot resolve package source link"):
            list(source_paths([self.repo.root / path], links))
        result = self.repo.analyze()
        target = result["graph"].targets["Feature"]
        self.assertFalse(target.partial)
        self.assertEqual(target.imports["Lib"]["file"], path)
        self.assertEqual(found(result, "unused"), {("Feature", "Other")})
        size = result["details"][("small_package", "Feature", lint_deps.SMALL_PACKAGE)]
        self.assertEqual(size["lines"], 3)
        code, out = self.repo.run("--fix-unused")
        self.assertEqual(code, 0, out)
        self.assertEqual((self.directory / "Package.swift").read_text(), simple("Feature", ["Lib"]))

    def test_copies_and_chain_to_materialized_source(self):
        source = "packages/Feature/Sources/Shared/A file.swift"
        self.repo.write(source, "import Lib")
        self.repo.write("packages/Feature/Sources/Feature/import Lib", "import Other\n")
        first = self.checkout_link("../Shared/A file.swift", "First.swift")
        second = self.checkout_link("../Shared/A file.swift", "Second.swift")
        for path in (first, second):
            (self.repo.root / path).write_bytes((self.repo.root / source).read_bytes())
        self.checkout_link("First.swift", "Third.swift")
        result = self.repo.analyze()
        self.assertFalse(result["graph"].targets["Feature"].partial)
        self.assertEqual(found(result, "unused"), {("Feature", "Other")})
        size = result["details"][("small_package", "Feature", lint_deps.SMALL_PACKAGE)]
        self.assertEqual(size["lines"], 4)

    def test_copy_of_materialized_link_stays_partial(self):
        source = "packages/Feature/Sources/Shared/A file.swift"
        self.repo.write(source, "import Lib\n")
        first = self.checkout_link("../Shared/A file.swift", "First.swift")
        second = self.checkout_link("First.swift", "Second.swift")
        for path in (first, second):
            (self.repo.root / path).write_bytes((self.repo.root / source).read_bytes())
        result = self.repo.analyze()
        self.assertTrue(result["graph"].targets["Feature"].partial)
        self.assertEqual(result["graph"].targets["Feature"].imports["Lib"]["file"], first)

    def test_stale_copies_and_materialized_external_links_stay_partial(self):
        source = "packages/Feature/Sources/Shared/A file.swift"
        self.repo.write(source, "import Lib\n")
        path = self.checkout_link("../Shared/A file.swift")
        self.repo.write(path, "import Other\n")
        result = self.repo.analyze()
        self.assertTrue(result["graph"].targets["Feature"].partial)
        self.assertNotIn("Other", result["graph"].targets["Feature"].imports)
        self.repo.write(path, "import Lib\n")
        external = "submodules/Shared.swift"
        self.repo.write(external, "import Lib\n")
        alias = self.checkout_link("../../../../submodules/Shared.swift", "External.swift")
        (self.repo.root / alias).write_bytes((self.repo.root / external).read_bytes())
        result = self.repo.analyze()
        self.assertTrue(result["graph"].targets["Feature"].partial)
        self.assertEqual(result["graph"].targets["Feature"].imports["Lib"]["file"], path)

    def test_materialized_copies_do_not_mask_missing_or_cyclic_sources(self):
        missing = self.checkout_link("../Shared/Missing.swift", "Missing.swift")
        loop = self.checkout_link("Loop.swift", "Loop.swift")
        for path in (missing, loop):
            self.repo.write(path, "import Lib\n")
        self.assertTrue(self.repo.analyze()["graph"].targets["Feature"].partial)
        self.assertNotIn("Lib", self.repo.analyze()["graph"].targets["Feature"].imports)

    def test_external_link_keeps_the_target_partial(self):
        self.repo.write("submodules/Shared.swift", "import Lib\n")
        self.checkout_link("../../../../submodules/Shared.swift")
        result = self.repo.analyze()
        self.assertFalse(found(result, "unused"))
        self.assertNotIn("Lib", result["graph"].targets["Feature"].imports)

    def test_link_chains_and_cycles(self):
        self.repo.write("packages/Feature/Sources/Shared.swift", "import Lib\n")
        self.checkout_link("../Shared.swift", "Intermediate")
        lower = self.directory / "Sources/Feature/intermediate"
        self.checkout_link("intermediate" if lower.is_file() else "Intermediate")
        self.assertEqual(found(self.repo.analyze(), "unused"), {("Feature", "Other")})
        with patch("os.path.realpath", os.path.abspath):
            self.assertEqual(found(self.repo.analyze(), "unused"), {("Feature", "Other")})
        self.checkout_link("Loop.swift", "Loop.swift")
        self.assertFalse(found(self.repo.analyze(), "unused"))

    def test_plain_file_containing_a_path_is_not_a_link(self):
        self.repo.write("packages/Feature/Sources/Shared.swift", "import Lib\n")
        path = "packages/Feature/Sources/Feature/Plain.swift"
        self.repo.write(path, "../Shared.swift")
        self.git("add", "--", path)
        self.assertIn(("Feature", "Lib"), found(self.repo.analyze(), "unused"))


class FixUnusedTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo(self)
        repo = self.repo
        for name in ("Lib", "Other", "Third"):
            repo.package(name, simple(name), repo.swift(name))

    def test_tracked_source_directory_cannot_shrink_the_baseline(self):
        repo = self.repo
        directory = repo.package("Feature", simple("Feature"), repo.swift("Feature", "Foundation"))
        source = directory / "Sources/Feature/Feature.swift"
        original_source = source.read_bytes()
        repo.write(lint_deps.BASELINE, {"small_package": {"Feature": ["small package"]}})
        baseline = repo.root / lint_deps.BASELINE
        original_baseline = baseline.read_bytes()
        subprocess.run(["git", "init", "-q"], cwd=repo.root, check=True, capture_output=True)
        subprocess.run(["git", "add", "packages"], cwd=repo.root, check=True, capture_output=True)

        source.unlink()
        source.mkdir()
        code, output = repo.run("--update-baseline")
        self.assertEqual(code, 1, output)
        self.assertIn("packages/Feature/Sources/Feature/Feature.swift is not a regular dependency input", output)
        self.assertEqual(baseline.read_bytes(), original_baseline)

        source.rmdir()
        source.write_bytes(original_source)
        repo.run("--update-baseline")
        self.assertEqual(json.loads(baseline.read_text())["small_package"]["Feature"], ["small package"])

    def test_sparse_sources_cannot_remove_a_needed_dependency(self):
        repo = self.repo
        directory = repo.package("Feature", simple("Feature", ["Lib", "Other", "Third"]), {
            "Sources/Feature/Visible/View.swift": "import Other\n",
            "Sources/Feature/Hidden/Slow.swift": "import Lib\n",
        })
        manifest = directory / "Package.swift"
        original = manifest.read_bytes()
        repo.write(lint_deps.BASELINE, {})
        baseline = repo.root / lint_deps.BASELINE
        original_baseline = baseline.read_bytes()

        def git(*args):
            subprocess.run(["git", *args], cwd=repo.root, check=True, capture_output=True)

        git("init", "-q")
        git("add", ".")
        git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture")
        git("sparse-checkout", "init", "--cone")
        git("sparse-checkout", "set", "packages/Lib", "packages/Other", "packages/Third",
            "packages/Feature/Sources/Feature/Visible", "tools")
        hidden = directory / "Sources/Feature/Hidden/Slow.swift"
        self.assertFalse(hidden.exists())
        for args in (("--fix-unused", "--package", "Feature"), ("--update-baseline",), ("--ci",)):
            with self.subTest(args=args):
                code, out = repo.run(*args)
                self.assertNotEqual(code, 0, out)
                self.assertIn("sparse checkout", out)
                self.assertIn("packages/Feature/Sources/Feature/Hidden/Slow.swift", out)
                self.assertEqual(manifest.read_bytes(), original)
                self.assertEqual(baseline.read_bytes(), original_baseline)
        git("sparse-checkout", "set", "packages", "tools")
        self.assertTrue(hidden.exists())
        code, out = repo.run("--fix-unused", "--package", "Feature")
        self.assertEqual(code, 0, out)
        self.assertEqual(manifest.read_text(), simple("Feature", ["Lib", "Other"]))
        hidden.unlink()
        code, out = repo.run("--fix-unused", "--package", "Feature")
        self.assertEqual(code, 0, out)
        self.assertEqual(manifest.read_text(), simple("Feature", ["Other"]))

    def test_keeps_escaped_and_conditional_multiline_imports(self):
        repo = self.repo
        source = """import `Lib`
#if os(Windows) || os(Linux)
@_exported
import /* shared */
    Other
#endif
// import Third
"""
        directory = repo.package("Feature", simple("Feature", ["Lib", "Other", "Third"]), repo.swift("Feature", extra=source))
        for _ in range(2):
            code, out = repo.run("--fix-unused")
            self.assertEqual(code, 0, out)
            self.assertEqual((directory / "Package.swift").read_text(), simple("Feature", ["Lib", "Other"]))

    def test_removes_deps_tuple(self):
        repo = self.repo
        directory = repo.package("Feature", simple("Feature", ["Lib", "Other"]), repo.swift("Feature", "Lib"))
        code, out = repo.run("--fix-unused")
        self.assertIn("--- a/packages/Feature/Package.swift\n+++ b/packages/Feature/Package.swift", out)
        self.assertIn('-    ("Other", "../Other"),', out)
        text = (directory / "Package.swift").read_text()
        self.assertNotIn("Other", text)
        self.assertFalse(found(repo.analyze(), "unused"))

    def test_removes_literal_product_and_its_package(self):
        repo = self.repo
        manifest = '''// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Feature",
    dependencies: [
        .package(name: "Lib", path: "../Lib"),
        .package(name: "Other", path: "../Other"),
        .package(name: "Third", path: "../Third"),
    ],
    targets: [
        .target(name: "Feature", dependencies: [.product(name: "Lib", package: "Lib"), .product(name: "Other", package: "Other"), .product(name: "Third", package: "Third")]),
        .testTarget(name: "FeatureTests", dependencies: ["Feature", .product(name: "Third", package: "Third")]),
    ]
)
'''
        directory = repo.package("Feature", manifest, {"Sources/Feature/F.swift": "import Lib\n", "Tests/FeatureTests/T.swift": "import Feature\n"})
        repo.run("--fix-unused")
        text = (directory / "Package.swift").read_text()
        self.assertNotIn('"Other"', text)
        self.assertIn('.package(name: "Third", path: "../Third")', text)
        self.assertIn('.target(name: "Feature", dependencies: [.product(name: "Lib", package: "Lib")]),', text)
        self.assertIn('.testTarget(name: "FeatureTests", dependencies: ["Feature", .product(name: "Third", package: "Third")])', text)
        self.assertEqual(found(repo.analyze(), "unused"), {("FeatureTests", "Third")})

    def test_keeps_shared_entries_still_used_elsewhere(self):
        repo = self.repo
        manifest = simple("Feature", ["Lib"], extra_targets='''
        .target(name: "FeatureKit", dependencies: deps.map { .product(name: $0.0, package: $0.0) }),''')
        directory = repo.package("Feature", manifest, {"Sources/Feature/F.swift": "import Foundation\n", "Sources/FeatureKit/K.swift": "import Lib\n"})
        code, out = repo.run("--fix-unused")
        self.assertIn("still used by another target", out)
        self.assertEqual((directory / "Package.swift").read_text(), manifest)

    def test_redundant_shared_core_member(self):
        repo = self.repo
        repo.package("SharedCore", simple("SharedCore", ["Lib"]), repo.swift("SharedCore"))
        directory = repo.package("Feature", simple("Feature", ["SharedCore", "Lib"]), repo.swift("Feature", "Lib"))
        repo.run("--fix-unused")
        text = (directory / "Package.swift").read_text()
        self.assertNotIn('("Lib", "../Lib")', text)
        self.assertIn('("SharedCore", "../SharedCore")', text)

    def test_appended_entry_is_removed_with_its_statement(self):
        repo = self.repo
        manifest = '''import PackageDescription
var deps: [Target.Dependency] = [.product(name: "Lib", package: "Lib")]
deps.append(.product(name: "Other", package: "Other"))

let package = Package(
    name: "Feature",
    dependencies: [
        .package(name: "Lib", path: "../Lib"),
        .package(name: "Other", path: "../Other"),
    ],
    targets: [.target(name: "Feature", dependencies: deps)]
)
'''
        directory = repo.package("Feature", manifest, repo.swift("Feature", "Lib"))
        repo.run("--fix-unused")
        text = (directory / "Package.swift").read_text()
        self.assertNotIn("append", text)
        self.assertNotIn('"Other"', text)
        evaluate(text)

    def test_link_only_libraries_are_left_alone(self):
        repo = self.repo
        repo.package("CLib", simple("CLib"), {"Sources/CLib/c.c": "int f(void) { return 0; }\n", "Sources/CLib/include/c.h": "int f(void);\n"})
        manifest = simple("Feature", ["Lib", "CLib"]).replace(
            "deps.map { .package(name: $0.0, path: $0.1) }",
            'deps.map { .package(name: $0.0, path: $0.1) } + [.package(name: "rnoise", path: "../../submodules/rnoise")]').replace(
            "deps.map { .product(name: $0.0, package: $0.0, condition: nil) }",
            'deps.map { .product(name: $0.0, package: $0.0, condition: nil) } + [.product(name: "rnoise", package: "rnoise")]')
        directory = repo.package("Feature", manifest, repo.swift("Feature", "Lib"))
        self.assertTrue({("Feature", "CLib"), ("Feature", "rnoise")} <= found(repo.analyze(), "unused"))
        code, out = repo.run("--fix-unused")
        self.assertIn("maybe needed only for linking", out)
        self.assertEqual((directory / "Package.swift").read_text(), manifest)
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        repo.write(lint_deps.ALLOW, {"Feature -> CLib": "links f() for the C callbacks", "Feature -> rnoise": "linked for denoising",
                                     "Feature -> Lib": "needed", "Feature -> Gone": "removed since"})
        code, out = repo.run("--ci")
        self.assertEqual(code, 0, out)
        repo.run("--update-baseline")
        self.assertEqual(set(json.loads((repo.root / lint_deps.ALLOW).read_text())), {"Feature -> CLib", "Feature -> rnoise", "Feature -> Lib"})
        code, out = repo.run("--ci")
        self.assertEqual(code, 0, out)

    def test_refuses_to_edit_while_a_manifest_is_unreadable(self):
        repo = self.repo
        directory = repo.package("Feature", simple("Feature", ["Lib", "Other"]), repo.swift("Feature", "Lib"))
        repo.package("Broken", "for x in [] {}\n", repo.swift("Broken"))
        code, out = repo.run("--fix-unused")
        self.assertEqual(code, 1)
        self.assertIn("refusing", out)
        self.assertIn('("Other", "../Other")', (directory / "Package.swift").read_text())
        code, out = repo.run("--update-baseline")
        self.assertEqual(code, 1)
        self.assertFalse((repo.root / lint_deps.BASELINE).exists())


class SourceScanTests(unittest.TestCase):
    def test_comments_and_line_breaks_between_import_tokens(self):
        text = '\ufeff@_exported\nimport /* note */ struct\n    `Kit`.Thing\n'
        (entry,) = lint_deps.swift_imports(text, through_last_import=True)
        self.assertEqual(entry[2], "Kit")
        self.assertIn("@_exported", entry[3])

    def test_imports_after_literals_and_in_extended_regex(self):
        text = '''let value = "x; import Hidden"; import First
let pattern = #/
#if os(Linux)
import Hidden
#endif
/#; @_spi(Test)import Second
import Cafe\u0301
'''
        self.assertEqual([entry[2] for entry in lint_deps.swift_imports(text)], ["First", "Second", "Cafe\u0301"])

    def test_strings_and_block_comments_hide_imports(self):
        text = 'import A\nlet s = """\nimport B\n#if X\n"""\n/* import C\n*/\nlet x = "a/*b"\nimport D\n'
        self.assertEqual([entry[2] for entry in lint_deps.swift_imports(text)], ["A", "D"])

    def test_block_comment_anywhere_in_a_line_hides_imports(self):
        text = 'let x = 1 /* import Gone */\nlet y = 2 /* note\n#if DEBUG\nimport Hidden\n*/\nimport Visible\n'
        entries = lint_deps.swift_imports(text)
        self.assertEqual([entry[2] for entry in entries if entry[2]], ["Visible"])
        self.assertEqual([entry[0] for entry in entries if entry[0]], [])

    def test_nested_block_comments_hide_imports_until_the_outer_close(self):
        text = '/* outer\n/* inner */\nimport Hidden\n*/\nimport Visible\n'
        self.assertEqual([entry[2] for entry in lint_deps.swift_imports(text)], ["Visible"])

    def test_line_comment_text_is_never_a_comment_or_string_opener(self):
        text = '// /* note\n// """\nlet s = "x /* y"\nlet t = #"/* raw */"#\nimport Visible\n'
        self.assertEqual([entry[2] for entry in lint_deps.swift_imports(text)], ["Visible"])

    def test_comment_markers_inside_interpolated_strings_hide_nothing(self):
        text = 'let s = "\\(foo("/*"))"\nlet r = #"\\#(bar("*/ /*"))"#\nimport Visible\n#if DEBUG\n#endif\n'
        entries = lint_deps.swift_imports(text)
        self.assertEqual([entry[2] for entry in entries if entry[2]], ["Visible"])
        self.assertEqual([entry[0] for entry in entries if entry[0]], ["#if", "#endif"])

    def test_raw_multiline_string_hides_imports(self):
        text = 'let s = #"""\nimport Hidden\n"""#\nimport Visible\n'
        self.assertEqual([entry[2] for entry in lint_deps.swift_imports(text)], ["Visible"])

    def test_joined_imports_count_and_other_statements_do_not(self):
        text = 'import A; import B; @testable import C\nlet s = "x; import Fake"\n// note; import Commented\n'
        self.assertEqual([entry[2] for entry in lint_deps.swift_imports(text)], ["A", "B", "C"])

    def test_manifest_is_not_a_source(self):
        repo = Repo(self)
        repo.package("Lib", simple("Lib"), repo.swift("Lib"))
        repo.package("Dot", simple("Dot", ["Lib"], sources_path="."), {"Sources/Dot.swift": "import Lib\n"})
        result = repo.analyze()
        self.assertNotIn("PackageDescription", result["graph"].targets["Dot"].imports)
        self.assertNotIn(("Dot", "Lib"), found(result, "unused"))

    def test_import_forms(self):
        text = '''import Foundation
@testable import Feature
@_exported import Kit
@preconcurrency import Old
public import Open
import struct Tools.Thing
// import Commented
let important = "import Fake"
    #if DEBUG
    import Debug
    #endif
'''
        entries = lint_deps.swift_imports(text)
        modules = [entry[2] for entry in entries if entry[2]]
        self.assertEqual(modules, ["Foundation", "Feature", "Kit", "Old", "Open", "Tools", "Debug"])
        self.assertEqual([entry[0] for entry in entries if entry[0]], ["#if", "#endif"])

    def test_imports_sharing_a_line(self):
        text = 'import A; import B;@testable import C\nlet a = 1; import D\n// see; import E\nlet s = "x; import F"\n'
        modules = [module for _, _, module, _ in lint_deps.swift_imports(text) if module]
        self.assertEqual(modules, ["A", "B", "C", "D"])

    def test_conditions(self):
        self.assertIs(lint_deps._condition("SHARE", {"SHARE"}, {"SHARE"}), True)
        self.assertIs(lint_deps._condition("!SHARE", set(), {"SHARE"}), True)
        self.assertIsNone(lint_deps._condition("DEBUG", set(), {"SHARE"}))
        self.assertIs(lint_deps._condition("os(macOS) && !SHARE", set(), {"SHARE"}), True)
        self.assertIs(lint_deps._condition("os(iOS) || os(visionOS)", set(), set()), False)
        self.assertIs(lint_deps._condition("swift(>=5.8)", set(), set()), True)

    def test_unsupported_statements_count_only_where_a_macos_manifest_runs_them(self):
        body = "package.targets = package.targets.filter { $0.isTest }\npackage.targets.append(.target(name: \"A\"))\n"
        guard = "let portable = ProcessInfo.processInfo.environment[\"PORTABLE\"] == \"1\"\n"
        self.assertIs(evaluate(guard + "if portable {\n" + body + "}\n")["portable"], False)
        for text in (body, guard + "if !portable {\n" + body + "}\n"):
            with self.subTest(text=text), self.assertRaises(ManifestError):
                evaluate(text)

    def test_a_loop_counts_only_where_the_manifest_runs_it(self):
        loop = "for target in package.targets where target.type == .regular {\n    if target.isTest { target.settings = [] }\n}\n"
        switch = "Context.environment[\"FAST\"] == \"1\""
        self.assertEqual(evaluate("if " + switch + " {\n" + loop + "}\nlet after = \"read\"\n")["after"], "read")
        for text in (loop, "if !(" + switch + ") {\n" + loop + "}\n", loop.rstrip("}\n")):
            with self.subTest(text=text), self.assertRaises(ManifestError):
                evaluate(text)

    def test_a_try_is_read_as_an_unknown_value(self):
        text = "let served = (try? String(contentsOfFile: \"a\", encoding: .utf8))?.contains(\"b\") ?? true ? [\"on\"] : []\nlet after = try! load(\"c\")\nlet last = \"read\"\n"
        self.assertEqual(evaluate(text)["last"], "read")

    def test_removal_spans(self):
        text = "[.a, .b, .c]"
        a, b, c = (text.index(x) for x in (".a", ".b", ".c"))
        cut = lint_deps.merge_spans([lint_deps.removal_span(text, (b, b + 2)), lint_deps.removal_span(text, (c, c + 2))], text)
        result = text
        for start, end in reversed(cut):
            result = result[:start] + result[end:]
        self.assertEqual(result, "[.a]")
        text = "[\n    .a,\n    .b,\n]"
        start = text.index(".b")
        cut = lint_deps.removal_span(text, (start, start + 2))
        self.assertEqual(text[:cut[0]] + text[cut[1]:], "[\n    .a,\n]")

    def test_fix_unused_keeps_linux_and_windows_dependencies(self):
        repo = Repo(self)
        repo.package("LinuxLib", simple("LinuxLib"), {"Sources/LinuxLib/LinuxLib.swift": "public struct LinuxValue {}\n"})
        repo.package("WinLib", simple("WinLib"), {"Sources/WinLib/WinLib.swift": "public struct WinValue {}\n"})
        repo.package("DeadLib", simple("DeadLib"), {"Sources/DeadLib/DeadLib.swift": "public struct DeadValue {}\n"})
        repo.package("Feature", simple("Feature", ["LinuxLib", "WinLib", "DeadLib"]), {
            "Sources/Feature/Feature.swift": (
                "#if os(Linux)\nimport LinuxLib\npublic typealias L = LinuxLib.LinuxValue\n"
                "#elseif os(Windows)\nimport WinLib\npublic typealias W = WinLib.WinValue\n"
                "#endif\n"
            ),
        })
        before = repo.analyze()
        self.assertEqual(found(before, "unused"), {("Feature", "LinuxLib"), ("Feature", "WinLib"), ("Feature", "DeadLib")})
        code, out = repo.run("--fix-unused")
        self.assertEqual(code, 0)
        self.assertIn("still used on Linux", out)
        self.assertIn("still used on Windows", out)
        with open(os.path.join(repo.root, "packages/Feature/Package.swift"), encoding="utf-8") as fh:
            manifest = fh.read()
        self.assertIn("LinuxLib", manifest)
        self.assertIn("WinLib", manifest)
        self.assertNotIn("DeadLib", manifest)
        code2, out2 = repo.run("--fix-unused")
        self.assertEqual(code2, 0)
        self.assertNotIn("--- a/packages/Feature/Package.swift", out2)

    def test_fix_unused_preserves_each_portable_manifest_architecture(self):
        for platform in ("Linux", "Windows"):
            for architecture, alternative in (("x86_64", "arm64"), ("arm64", "x86_64")):
                with self.subTest(platform=platform, architecture=architecture):
                    repo = Repo(self)
                    repo.package("Native", simple("Native"))
                    repo.package("Dead", simple("Dead"))
                    manifest = simple("Feature", ["Native", "Dead"], sources_path="Sources/Normal")
                    branch = f"""#if os({platform}) && arch({alternative})
let featurePath = "Sources/Normal"
#elseif os({platform}) && arch({architecture})
let featurePath = "Sources/Specific"
#else
let featurePath = "Sources/Normal"
#endif
"""
                    manifest = manifest.replace("let package = Package(", branch + "let package = Package(")
                    manifest = manifest.replace('path: "Sources/Normal"', "path: featurePath")
                    folder = repo.package("Feature", manifest, {
                        "Sources/Normal/Feature.swift": "public let ordinary = 1\n",
                        "Sources/Specific/Feature.swift": "import Native\npublic let specific = 1\n",
                    })
                    code, output = repo.run("--fix-unused")
                    self.assertEqual(code, 0, output)
                    after = (folder / "Package.swift").read_text()
                    self.assertIn('("Native", "../Native")', after, output)
                    self.assertNotIn('("Dead", "../Dead")', after, output)

    def test_fix_unused_keeps_shared_package_used_by_platform_target(self):
        repo = Repo(self)
        repo.package("SharedDep", simple("SharedDep"), {"Sources/SharedDep/SharedDep.swift": "public struct SharedValue {}\n"})
        manifest = '''// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Multi",
    dependencies: [
        .package(path: "../SharedDep"),
    ],
    targets: [
        .target(name: "Core", dependencies: [.product(name: "SharedDep", package: "SharedDep")]),
        .target(name: "LinuxAdapter", dependencies: [.product(name: "SharedDep", package: "SharedDep", condition: .when(platforms: [.linux]))]),
    ]
)
'''
        repo.package("Multi", manifest, {
            "Sources/Core/Core.swift": "public let core = 1\n",
            "Sources/LinuxAdapter/LinuxAdapter.swift": "#if os(Linux)\nimport SharedDep\npublic typealias S = SharedDep.SharedValue\n#endif\n",
        })
        code, out = repo.run("--fix-unused")
        self.assertEqual(code, 0)
        self.assertIn("still used on Linux", out)
        with open(os.path.join(repo.root, "packages/Multi/Package.swift"), encoding="utf-8") as fh:
            after = fh.read()
        self.assertIn('.package(path: "../SharedDep")', after)
        self.assertIn('.when(platforms: [.linux])', after)

    def test_a_dependency_for_android_is_not_one_of_the_mac(self):
        repo = Repo(self)
        repo.package("Base", simple("Base"), {"Sources/Base/Base.swift": "public struct BaseValue {}\n"})
        repo.package("Consumer", simple("Consumer", ["Base"]).replace("condition: nil", "condition: .when(platforms: [.linux, .android])"),
                     {"Sources/Consumer/Consumer.swift": "import Base\n"})
        dependency = lint_deps.Graph(repo.root).targets["Consumer"].dependencies[0]
        self.assertEqual(dependency.platforms, {"Linux", "android"})
        self.assertFalse(dependency.is_on_mac)
        self.assertTrue(dependency.is_on("Linux"))

    def test_fix_unused_keeps_exported_dependency_on_linux(self):
        repo = Repo(self)
        repo.package("Base", simple("Base"), {"Sources/Base/Base.swift": "public struct BaseValue {}\n"})
        repo.package("Reexport", simple("Reexport", ["Base"]), {
            "Sources/Reexport/Reexport.swift": "#if os(Linux)\n@_exported import Base\n#endif\n",
        })
        repo.package("Consumer", simple("Consumer", ["Reexport"]), {
            "Sources/Consumer/Consumer.swift": "#if os(Linux)\nimport Base\npublic typealias B = Base.BaseValue\n#endif\n",
        })
        code, out = repo.run("--fix-unused")
        self.assertEqual(code, 0)
        self.assertIn("still used on Linux", out)
        with open(os.path.join(repo.root, "packages/Consumer/Package.swift"), encoding="utf-8") as fh:
            consumer_manifest = fh.read()
        self.assertIn("Reexport", consumer_manifest)


if __name__ == "__main__":
    unittest.main()
