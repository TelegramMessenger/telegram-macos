import ntpath
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from io import StringIO
from pathlib import Path
from unittest.mock import ANY, Mock, patch

tgcheck = runpy.run_path(str(Path(__file__).resolve().parents[1] / "tgcheck"))
changed_files = tgcheck["changed_files"]


def git(root, *args):
    return subprocess.check_output([
        "git", "-C", str(root), "-c", "user.name=Test", "-c", "user.email=test@example.org",
        "-c", "commit.gpgSign=false", *args
    ], text=True).strip()


def copy_tgcheck(root):
    tools = Path(__file__).resolve().parents[1]
    (root / "tools/loom").mkdir(parents=True)
    for path in ("tgcheck", "native_bash.py", "loom/layout_gate.py"):
        shutil.copyfile(tools / path, root / "tools" / path)


class OptionTests(unittest.TestCase):
    def test_equals_options_reach_layout_and_target_checks(self):
        main = tgcheck["main"]
        target = {"path": "packages/Demo"}
        changes = Mock(return_value=["Demo.swift"])
        no_common_ancestor = subprocess.CompletedProcess([], 1, b"")
        layout = subprocess.CompletedProcess([], 0)
        with patch.object(subprocess, "run", side_effect=[no_common_ancestor, layout]) as run, \
                patch.dict(main.__globals__, changed_files=changes,
                           resolve=lambda arg, get_targets: ([target], None) if arg == "Demo.swift" else ([], "missing"),
                           typecheck=lambda target, dd, *args: (0 if dd == "build=a" else 2, [])):
            self.assertEqual(main(["--changed", "--base=origin/loom", "--dd=build=a"]), 0)
            self.assertEqual(run.call_args_list[0].args[0][-3:], ["merge-base", "origin/loom", "HEAD"])
            self.assertEqual(run.call_args.args[0][-2:], ["--base", "origin/loom"])
            changes.assert_called_once_with("origin/loom")

    def test_other_drive_reports_the_argument_and_continues(self):
        main = tgcheck["main"]
        resolve = Mock(return_value=([], None))
        with patch.dict(main.__globals__, ROOT=r"C:\repo", resolve=resolve), patch("os.path", ntpath):
            with patch("sys.stderr", new_callable=StringIO) as errors:
                self.assertEqual(main([r"Z:\Other.swift", "Demo"]), 2)
                self.assertIn(r"Z:\Other.swift", errors.getvalue())
        resolve.assert_called_once_with("Demo", ANY)

    def test_missing_values_stop_before_changed_checks(self):
        main = tgcheck["main"]
        with patch.object(subprocess, "run") as run, patch("sys.stderr", new_callable=StringIO) as errors:
            for option in ("--base", "--dd", "--flavour", "--flavor"):
                for suffix in ([], ["--verbose"], [""]):
                    with self.subTest(option=option, suffix=suffix):
                        errors.seek(0)
                        errors.truncate()
                        self.assertEqual(main(["--changed", option, *suffix]), 2)
                        self.assertIn(option, errors.getvalue())
            for option in ("--base=", "--dd=", "--flavour=", "--flavor=", "--bsae=HEAD"):
                self.assertEqual(main(["--changed", option]), 2)
            run.assert_not_called()

    def test_changed_reports_a_named_target_that_does_not_exist(self):
        main = tgcheck["main"]
        check = Mock(return_value=(0, []))
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            package = root / "packages/Demo"
            (package / "Sources/Demo").mkdir(parents=True)
            (package / "Sources/Demo/Keep.swift").touch()
            (package / "Package.swift").write_text('let package = Package(name: "Demo", targets: [.target(name: "Demo")])', encoding="utf-8")
            for changes in ([], ["packages/Demo/Sources/Demo/Keep.swift", "tools/Loose.swift"]):
                with self.subTest(changes=changes), \
                        patch.dict(main.__globals__, ROOT=directory, typecheck=check, changed_files=lambda base: list(changes)), \
                        patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"")), \
                        patch("sys.stdout", new_callable=StringIO) as output:
                    check.reset_mock()
                    self.assertEqual(main(["--changed", "Demmo"]), 2)
                    self.assertEqual(output.getvalue().splitlines()[:1], ["no package, target or file named 'Demmo'"])
                    self.assertNotIn("Loose.swift", output.getvalue())
                    self.assertEqual([call.args[0]["name"] for call in check.call_args_list], ["Demo"] if changes else [])
                    output.seek(0)
                    output.truncate()
                    self.assertEqual(main(["--changed"]), 0)
                    self.assertNotIn("Loose.swift", output.getvalue())


class ToolchainTests(unittest.TestCase):
    def test_unavailable_sdk_stops_before_invoking_swiftc(self):
        check = tgcheck["typecheck"]
        target = {"name": "Demo", "package_identity": "demo"}
        with tempfile.TemporaryDirectory() as root, patch.dict(check.__globals__, sources=lambda _: ["Demo.swift"],
                                                               pick_dd=lambda *_: (root, [])):
            for reply in [FileNotFoundError("xcrun"), subprocess.CompletedProcess([], 1, b"partial", b"missing SDK"),
                          subprocess.CompletedProcess([], 0, b"\n", b"")]:
                with self.subTest(reply=reply), patch.object(subprocess, "run", side_effect=[reply]) as run:
                    code, lines = check(target, root, False, False, root)
                    self.assertEqual(code, 2)
                    self.assertIn("xcrun", lines[0])
                    self.assertIn("Demo", lines[0])
                    run.assert_called_once()

    def test_1013_reports_a_missing_xcrun(self):
        with patch.object(subprocess, "run", side_effect=FileNotFoundError("xcrun")), patch("sys.stdout", new_callable=StringIO) as out:
            self.assertEqual(tgcheck["check_1013"](["packages/HLSPlayback"], "scratch"), 2)
            self.assertIn("cannot run xcrun", out.getvalue())


class SourceTests(unittest.TestCase):

    def test_each_invocation_reads_a_package_once_and_sees_manifest_changes(self):
        main = tgcheck["main"]
        targets = Mock(wraps=tgcheck["targets_of"])
        check = Mock(return_value=(0, []))
        with tempfile.TemporaryDirectory() as root, patch("sys.stdout", new_callable=StringIO), \
                patch.dict(main.__globals__, ROOT=root, targets_of=targets, typecheck=check):
            package = Path(root, "packages/Demo")
            (package / "Sources").mkdir(parents=True)
            files = [package / "Sources" / name for name in ("One.swift", "Two.swift")]
            for file in files:
                file.touch()
            arguments = [str(file) for file in files] + ["Demo"]
            for name in ("First", "Second"):
                (package / "Package.swift").write_text(
                    f'let package = Package(name: "Demo", targets: [.target(name: "{name}", path: "Sources")])')
                targets.reset_mock()
                self.assertEqual(main(arguments), 0)
                targets.assert_called_once_with(str(package))
                self.assertEqual(check.call_args.args[0]["name"], name)
            targets.reset_mock()
            with patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"")) as run:
                self.assertEqual(main(["--1013", *arguments]), 0)
                targets.assert_called_once_with(str(package))
                run.assert_called_once()
                self.assertIn("Second", run.call_args.args[0])

    def test_macos_checks_only_the_active_manifest_target_and_its_flags(self):
        with tempfile.TemporaryDirectory() as directory:
            package = Path(directory, "packages/Gallery")
            for part in ("Sources/Full/Captions", "Sources/Full/Docs"):
                (package / part).mkdir(parents=True, exist_ok=True)
            (package / "Package.swift").write_text(
                '#if os(macOS)\n'
                'let package = Package(name: "Gallery", targets: [\n'
                '  .target(name: "Gallery", path: "Sources/Full", exclude: ["Docs"], '
                'swiftSettings: [.define("MAC_HOST")])])\n'
                '#else\n'
                'let package = Package(name: "Gallery", targets: [\n'
                '  .target(name: "Gallery", path: "Sources/Full/Captions", '
                'swiftSettings: [.define("PORTABLE")])])\n'
                '#endif\n'
            )
            file = package / "Sources/Full/Captions/Caption.swift"
            file.touch()
            resolve = tgcheck["resolve"]
            with patch.dict(resolve.__globals__, ROOT=directory):
                for argument in ("Gallery", str(file)):
                    with self.subTest(argument=argument):
                        targets, problem = resolve(argument)
                        self.assertIsNone(problem)
                        self.assertEqual([(t["path"], t["exclude"], tgcheck["swift_arguments"](t, "debug")) for t in targets],
                                         [("packages/Gallery/Sources/Full", ["Docs"], ["-D", "MAC_HOST"])])

    def test_typecheck_applies_mac_swift_settings_for_each_configuration(self):
        with tempfile.TemporaryDirectory() as directory:
            package = Path(directory, "packages/Video")
            sources = package / "Sources/Video"
            sources.mkdir(parents=True)
            (sources / "Video.swift").touch()
            (package / "Package.swift").write_text(
                'let portable = Context.environment["LOOM_PORTABLE"] == "1"\n'
                'let native: [SwiftSetting] = [.define("NATIVE", .when(platforms: [.macOS])), '
                '.unsafeFlags(["-Xcc", "-DCODEC=1"], .when(platforms: [.macOS], configuration: .release))]\n'
                'let package = Package(name: "Video", targets: [.target(name: "Video", '
                'cSettings: [.define("C_ONLY")], swiftSettings: portable ? [.define("PORTABLE")] : native + ['
                '.define("DEVELOPMENT", .when(configuration: .debug)), '
                '.unsafeFlags(["-module-alias", "CoreGraphics=LoomGeometry"], .when(platforms: [.linux, .windows]))])])\n'
            )
            check = tgcheck["typecheck"]
            with patch.dict(check.__globals__, ROOT=directory, known_modules=set), \
                    patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"/sdk")) as run:
                target, = tgcheck["targets_of"](str(package))
                for flavour in ("debug", "stable", "debug"):
                    self.assertEqual(check(target, directory, False, False, directory, flavour)[0], 0)
                    command = run.call_args.args[0]
                    expected = ["-D", "NATIVE"] + (["-D", "DEVELOPMENT"] if flavour == "debug" else ["-Xcc", "-DCODEC=1"])
                    self.assertEqual(command[command.index("-parse-as-library") + 1:command.index(str(sources / "Video.swift"))], expected)

    def test_exclude_uses_only_the_active_paths_inside_the_list(self):
        with tempfile.TemporaryDirectory() as directory:
            package = Path(directory, "packages/Video")
            for name in ("Mac", "Portable", "Common"):
                folder = package / "Sources" / name
                folder.mkdir(parents=True)
                (folder / (name + ".swift")).touch()
            (package / "Package.swift").write_text(
                'let portable = Context.environment["LOOM_PORTABLE"] == "1"\n'
                'let package = Package(name: "Video", targets: [\n'
                '  .target(name: "Video", path: "Sources", exclude: [portable ? "Mac" : "Portable"])])\n'
            )
            resolve = tgcheck["resolve"]
            with patch.dict(resolve.__globals__, ROOT=directory):
                targets, problem = resolve("Video")
                self.assertIsNone(problem)
                self.assertEqual([Path(p).name for p in tgcheck["sources"](targets[0])],
                                 ["Common.swift", "Mac.swift"])

    def test_named_exclusions_apply_with_explicit_sources(self):
        with tempfile.TemporaryDirectory() as directory:
            package = Path(directory, "packages/Player")
            folder = package / "Sources/Player"
            folder.mkdir(parents=True)
            for name in ("Shared", "Native", "Other"):
                (folder / (name + ".swift")).touch()
            (package / "Package.swift").write_text(
                'let excluded = ["Other.swift"]\n'
                'let package = Package(name: "Player", targets: [\n'
                '  .target(name: "Player", exclude: excluded, sources: ["Native.swift", "Other.swift"])])\n'
            )
            resolve = tgcheck["resolve"]
            with patch.dict(resolve.__globals__, ROOT=directory):
                targets, problem = resolve("Player")
                self.assertIsNone(problem)
                self.assertEqual(tgcheck["sources"](targets[0]), [str(folder / "Native.swift")])

    def test_unhandled_compiler_condition_keeps_best_effort_discovery(self):
        with tempfile.TemporaryDirectory() as directory:
            package = Path(directory, "packages/Demo")
            package.mkdir(parents=True)
            (package / "Package.swift").write_text(
                'let package = Package(name: "Demo", targets: [.target(name: "Demo", exclude: ["Docs"], '
                'swiftSettings: [.define("LOCAL"), .unsafeFlags(["-Xcc", "-DFLAG"])])])\n'
                '#if swift(>=6.0)\nlet extra = true\n#endif\n'
            )
            resolve = tgcheck["resolve"]
            with patch.dict(resolve.__globals__, ROOT=directory):
                targets, problem = resolve("Demo")
                self.assertIsNone(problem)
                self.assertEqual([t["name"] for t in targets], ["Demo"])
                self.assertEqual(targets[0]["exclude"], ["Docs"])
                self.assertEqual(tgcheck["swift_arguments"](targets[0], "debug"), ["-D", "LOCAL", "-Xcc", "-DFLAG"])

    def test_package_lookup_stops_at_the_checkout_boundary(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "repo"
            root.mkdir()
            lookup = tgcheck["package_dir_of"]
            with patch.dict(lookup.__globals__, ROOT=str(root)):
                for package in (root / "Demo", root.with_name("repo-copy") / "Demo"):
                    package.mkdir(parents=True)
                    (package / "Package.swift").touch()
                    source = package / "File.swift"
                    source.touch()
                    expected = str(package) if package.parent == root else None
                    self.assertEqual(lookup(str(source)), expected)

    def test_package_root_target_does_not_typecheck_its_manifest(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            package = root / "packages/Demo"
            package.mkdir(parents=True)
            (package / "Package.swift").write_text(
                'let package = Package(name: "Demo", targets: [.target(name: "Demo", path: ".")])'
            )
            (package / "Demo.c").touch()
            resolve = tgcheck["resolve"]
            with patch.dict(resolve.__globals__, ROOT=directory):
                targets, problem = resolve("packages/Demo")
                self.assertIsNone(problem)
                self.assertEqual(tgcheck["sources"](targets[0]), [])
                self.assertEqual(tgcheck["typecheck"](targets[0], None, False, False, directory), (0, ["Demo has no Swift sources"]))
                nested = package / "Models/Package.swift"
                nested.parent.mkdir()
                nested.touch()
                self.assertEqual(tgcheck["sources"](targets[0]), [str(nested)])

    def test_slash_delimited_target_excludes_files_and_directories(self):
        with tempfile.TemporaryDirectory() as directory:
            target = {"path": "packages/Demo/Sources/Demo", "exclude": ["Skip.swift", "Icons"]}
            top = Path(directory) / target["path"]
            (top / "Icons").mkdir(parents=True)
            (top / "Keep.swift").touch()
            (top / "Skip.swift").touch()
            (top / "Icons" / "Generated.swift").touch()
            sources = tgcheck["sources"]
            with patch.dict(sources.__globals__, ROOT=directory):
                self.assertEqual(sources(target), [str(top / "Keep.swift")])


class ChangedFilesTests(unittest.TestCase):
    def test_removed_swift_files_only_select_their_remaining_owners(self):
        main = tgcheck["main"]
        check = Mock(return_value=(0, []))
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            package = root / "packages/Demo"
            for folder in ("Sources/Live", "Sources/Other", "Tests/DemoTests"):
                (package / folder).mkdir(parents=True)
                (package / folder / "Keep.swift").touch()
            (package / "Package.swift").write_text(
                'let package = Package(name: "Demo", targets: [.target(name: "Live"), '
                '.target(name: "Other"), .testTarget(name: "DemoTests")])')
            removed = "packages/Demo/Sources/Gone/View.swift"
            changes = [removed, "packages/Demo/Tests/DemoTests/Old.swift", "packages/Demo/Sources/Live/Old/View.swift"]
            with patch.dict(main.__globals__, ROOT=directory, typecheck=check, changed_files=lambda base: changes), \
                    patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"")), \
                    patch("sys.stdout", new_callable=StringIO):
                self.assertEqual(main(["--changed"]), 0)
                self.assertEqual([call.args[0]["name"] for call in check.call_args_list], ["Live"])
                check.reset_mock()
                self.assertEqual(main(["packages/Demo/Sources"]), 0)
                self.assertCountEqual([call.args[0]["name"] for call in check.call_args_list], ["Live", "Other"])
                self.assertEqual(main([removed]), 2)
                self.assertEqual(main(["--1013", removed]), 2)

    def test_missing_source_outside_a_package_does_not_search_all_manifests(self):
        resolve = tgcheck["resolve"]
        search = Mock(return_value=[])
        with tempfile.TemporaryDirectory() as directory, patch.dict(resolve.__globals__, ROOT=directory, package_manifests=search):
            targets, problem = resolve("packages/Removed/Sources/Old.swift")
            self.assertIsNone(targets)
            self.assertTrue(problem)
            search.assert_not_called()

    def test_upstream_only_changes_do_not_trigger_layout_or_swift_checks(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            git(root, "init", "-q")
            screen = root / "packages/Demo/Loom/demo.loom"
            screen.parent.mkdir(parents=True)
            screen.write_text('Text("Demo")\n')
            budget = screen.with_suffix(".budget.json")
            budget.write_text('{"firstFrameMs": 50}\n')
            git(root, "add", "packages")
            git(root, "commit", "-qm", "Base")
            budget.write_text('{"firstFrameMs": 40}\n')
            (root / "Upstream.swift").touch()
            git(root, "add", ".")
            git(root, "commit", "-qm", "Upstream")
            upstream = git(root, "rev-parse", "HEAD")
            git(root, "checkout", "-q", "--detach", "HEAD~")
            copy_tgcheck(root)
            git(root, "add", "tools")
            git(root, "commit", "-qm", "Topic")
            command = [sys.executable, "-B", "tools/tgcheck", "--changed", "--base"]
            result = subprocess.run(command + [upstream], cwd=root, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(b"no changed Swift files", result.stdout)
            invalid = subprocess.run(command + ["missing-revision"], cwd=root, capture_output=True)
            self.assertNotEqual(invalid.returncode, 0)
            self.assertIn(b"missing-revision", invalid.stderr)
            self.assertNotIn(b"no changed Swift files", invalid.stdout)

    def test_changed_sources_select_linked_targets_once_per_package(self):
        main = tgcheck["main"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            package = root / "packages/Demo"
            for name in ("Demo", "Share", "Excluded", "Partial"):
                (package / "Sources" / name).mkdir(parents=True)
            (package / "Package.swift").write_text(
                'let package = Package(name: "Demo", targets: ['
                '.target(name: "Demo"), .target(name: "Share", swiftSettings: [.define("SHARE")]), '
                '.target(name: "Excluded", exclude: ["Link.swift"]), '
                '.target(name: "Partial", sources: ["Other.swift"])])'
            )
            nested = package / "Sources/Demo/Nested"
            nested.mkdir()
            files = [nested / name for name in ("Value.swift", "Second.swift")]
            for file in files:
                file.touch()
            try:
                for name in ("Share", "Excluded", "Partial"):
                    (package / "Sources" / name / "Link.swift").symlink_to("../Demo/Nested/Value.swift")
            except OSError as error:
                self.skipTest(str(error))
            (package / "Sources/Share/Second.swift").symlink_to("../Demo/Nested/Second.swift")
            (package / "Sources/Partial/Other.swift").touch()
            targets = Mock(wraps=tgcheck["targets_of"])
            check = Mock(return_value=(0, []))
            changes = [file.relative_to(root).as_posix() for file in files]
            with patch.dict(main.__globals__, ROOT=str(root), targets_of=targets, typecheck=check, changed_files=lambda base: changes), \
                    patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0)):
                for deleted in (False, True):
                    if deleted:
                        for file in files:
                            file.unlink()
                    targets.reset_mock()
                    check.reset_mock()
                    self.assertEqual(main(["--changed"]), 0)
                    targets.assert_called_once_with(str(package))
                    self.assertCountEqual([c.args[0]["name"] for c in check.call_args_list], ["Demo", "Share"])

    def test_upstream_only_changes_do_not_trigger_layout_or_swift_checks(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            git(root, "init", "-q")
            screen = root / "packages/Demo/Loom/demo.loom"
            screen.parent.mkdir(parents=True)
            screen.write_text('Text("Demo")\n')
            budget = screen.with_suffix(".budget.json")
            budget.write_text('{"firstFrameMs": 50}\n')
            git(root, "add", "packages")
            git(root, "commit", "-qm", "Base")
            budget.write_text('{"firstFrameMs": 40}\n')
            (root / "Upstream.swift").touch()
            git(root, "add", ".")
            git(root, "commit", "-qm", "Upstream")
            upstream = git(root, "rev-parse", "HEAD")
            git(root, "checkout", "-q", "--detach", "HEAD~")
            copy_tgcheck(root)
            git(root, "add", "tools")
            git(root, "commit", "-qm", "Topic")
            command = [sys.executable, "-B", "tools/tgcheck", "--changed", "--base"]
            result = subprocess.run(command + [upstream], cwd=root, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(b"no changed Swift files", result.stdout)
            invalid = subprocess.run(command + ["missing-revision"], cwd=root, capture_output=True)
            self.assertNotEqual(invalid.returncode, 0)
            self.assertIn(b"missing-revision", invalid.stderr)
            self.assertNotIn(b"no changed Swift files", invalid.stdout)

    def test_moves_keep_the_source_target_even_when_the_destination_is_not_swift(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            nested = root / "tools/agent-harness"
            nested.mkdir(parents=True)
            git(root, "init", "-q")
            git(nested, "init", "-q")
            expected = []
            for repo, folder in [(nested, "Packages"), (root, "packages")]:
                source = repo / folder / "First" / "Model.swift"
                source.parent.mkdir(parents=True)
                source.write_text("struct Model {}\n")
                git(repo, "config", "diff.renames", "true")
                git(repo, "add", folder)
                git(repo, "commit", "-qm", "Base")
                if repo == nested:
                    git(root, "update-index", "--add", "--cacheinfo",
                        "160000", git(nested, "rev-parse", "HEAD"), "tools/agent-harness")
                destination = repo / folder / "Second" / ("Model.txt" if repo == nested else "Model.swift")
                destination.parent.mkdir()
                git(repo, "mv", source.relative_to(repo), destination.relative_to(repo))
                expected.append(source.relative_to(root).as_posix())
            expected.append("packages/Second/Model.swift")
            with patch.dict(changed_files.__globals__, ROOT=directory):
                self.assertEqual(changed_files("HEAD"), sorted(expected))

    def test_missing_harness_commit_is_not_a_clean_diff(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            nested = root / "tools/agent-harness"
            nested.mkdir(parents=True)
            git(root, "init", "-q")
            git(nested, "init", "-q")
            git(root, "commit", "--allow-empty", "-qm", "Before harness")
            pin = git(root, "rev-parse", "HEAD")
            git(root, "update-index", "--add", "--cacheinfo", "160000", pin, "tools/agent-harness")
            git(root, "commit", "-qm", "Pin unavailable commit")
            copy_tgcheck(root)
            command = [sys.executable, "-B", "tools/tgcheck", "--changed", "--base"]
            before = subprocess.run(command + ["HEAD~"], cwd=root, capture_output=True)
            self.assertEqual(before.returncode, 0, before.stderr)
            result = subprocess.run(command + ["HEAD"], cwd=root, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"cannot list changed Swift files", result.stderr)
            self.assertNotIn(b"no changed Swift files", result.stdout)

    def test_changed_swift_paths_in_checkout_and_dictator(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            nested = root / "tools/agent-harness"
            nested.mkdir(parents=True)
            git(root, "init", "-q")
            git(nested, "init", "-q")
            expected = []
            for repo, folder in [(nested, "Packages"), (root, "packages")]:
                sources = repo / folder
                sources.mkdir()
                tracked = sources / "Экран.swift"
                tracked.touch()
                git(repo, "add", folder)
                git(repo, "commit", "-qm", "Base")
                if repo == nested:
                    git(root, "update-index", "--add", "--cacheinfo",
                        "160000", git(nested, "rev-parse", "HEAD"), "tools/agent-harness")
                tracked.write_text("let value = 1\n")
                added = sources / "Меню 1.swift"
                added.touch()
                (sources / "Текст.txt").touch()
                expected.extend(path.relative_to(root).as_posix() for path in (tracked, added))

            (nested / "Outside.swift").touch()
            with patch.dict(changed_files.__globals__, ROOT=directory):
                for quoted in ("true", "false"):
                    with self.subTest(quotePath=quoted):
                        for repo in (root, nested):
                            git(repo, "config", "core.quotePath", quoted)
                        self.assertEqual(changed_files("HEAD"), sorted(expected))

    def test_sources_respects_explicit_manifest_sources(self):
        targets_of = tgcheck["targets_of"]
        sources = tgcheck["sources"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            pkg = root / "packages/Demo"
            (pkg / "Sources/Mix/Sub").mkdir(parents=True)
            (pkg / "Sources/Mix/Keep.swift").write_text("let a = 1\n")
            (pkg / "Sources/Mix/Other.swift").write_text("let b = 2\n")
            (pkg / "Sources/Mix/Sub/InSub.swift").write_text("let c = 3\n")
            (pkg / "Sources/Mix/Sub/Skip.swift").write_text("let d = 4\n")
            (pkg / "Sources/Mix/Native.mm").write_text("int f() { return 0; }\n")
            (pkg / "Sources/Default").mkdir(parents=True)
            (pkg / "Sources/Default/All.swift").write_text("let e = 5\n")
            (pkg / "Package.swift").write_text(
                '// swift-tools-version:5.9\n'
                'import PackageDescription\n'
                'let package = Package(\n'
                '    name: "Demo",\n'
                '    targets: [\n'
                '        .target(name: "Filtered", path: "Sources/Mix", exclude: ["Sub/Skip.swift"], sources: ["Keep.swift", "Sub"]),\n'
                '        .target(name: "NativeOnly", path: "Sources/Mix", sources: ["Native.mm"]),\n'
                '        .target(name: "Default", path: "Sources/Default"),\n'
                '    ]\n'
                ')\n'
            )
            with patch.dict(targets_of.__globals__, ROOT=directory):
                by_name = {t["name"]: t for t in targets_of(str(pkg))}
                self.assertEqual(
                    [Path(p).relative_to(pkg).as_posix() for p in sources(by_name["Filtered"])],
                    ["Sources/Mix/Keep.swift", "Sources/Mix/Sub/InSub.swift"],
                )
                self.assertEqual(sources(by_name["NativeOnly"]), [])
                self.assertEqual(
                    [Path(p).relative_to(pkg).as_posix() for p in sources(by_name["Default"])],
                    ["Sources/Default/All.swift"],
                )

    def test_calls_media_isolation_native_target_collects_no_swift_sources(self):
        targets_of = tgcheck["targets_of"]
        sources = tgcheck["sources"]
        repo = Path(__file__).resolve().parents[2]
        by_name = {t["name"]: t for t in targets_of(str(repo / "packages/CallsMediaIsolation"))}
        self.assertEqual(sources(by_name["CallsRemoteVideoClient"]), [])

    def test_app_arguments_strips_separated_channel_define(self):
        args, _ = tgcheck["app_arguments"](["swiftc", "-D", "DEBUG", "-D", "CUSTOM"], "stable", "/unused")
        self.assertNotIn("DEBUG", args)
        self.assertIn("CUSTOM", args)
        self.assertIn("STABLE", args)

    def test_app_arguments_consumes_separated_job_count(self):
        args, _ = tgcheck["app_arguments"](["swiftc", "-j", "8"], "stable", "/unused")
        self.assertNotIn("8", args)

    def test_diagnostics_accepts_unknown_without_line_number(self):
        self.assertEqual(
            tgcheck["diagnostics"]("<unknown>: error: no such module Foo", False),
            ["<unknown>: error: no such module Foo"],
        )


if __name__ == "__main__":
    unittest.main()
