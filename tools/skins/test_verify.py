import importlib.machinery
import importlib.util
import json
import os
import platform
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path, PureWindowsPath
from unittest.mock import patch

loader = importlib.machinery.SourceFileLoader("skin_verify", str(Path(__file__).with_name("verify")))
verify = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(verify)

PRELUDE = """
component Label(text) { Text(text) }
component Icon() { Image("icon") }
component Surface() { content }
component Separator() { Rect() }
component Row() { Label("Title") }
component Page() { Surface { Row() } }
"""


def on_a_windows_code_page(command, run=subprocess.run, **options):
    if options.get("text"):
        options.setdefault("encoding", "cp1252")
    return run(command, **options)


class ToolOutputTests(unittest.TestCase):
    def test_compiler_discovery_uses_only_successful_stdout(self):
        child = f"""import os, runpy, sys
scope = runpy.run_path({str(Path(__file__).with_name("verify"))!r})["main"].__globals__
scope["matrix"] = lambda: ({{}}, {{}})
scope["use_desktop_runner"] = lambda: False
tool = sys.argv[1]
scope["packer"]["loom_command"] = lambda arg: [sys.executable, "-c", tool, arg]
def verify_all(*args):
    print("compiler", os.environ["LOOM_BIN"])
    return {{"builtin": []}}
scope["verify_all"] = verify_all
sys.argv = ["verify", "builtin"]
scope["main"]()
"""
        env = dict(os.environ, PYTHONIOENCODING="utf-8")
        env.pop("LOOM_BIN", None)
        for tool, accepted, diagnostic in (
            ('print("warning: unused function", file=sys.stderr); print(sys.executable)', True, "warning: unused function"),
            ('print(sys.executable); sys.exit(3)', False, "exited with status 3"),
            ('print(sys.executable, file=sys.stderr)', False, "Cannot find the Loom compiler"),
        ):
            with self.subTest(tool=tool):
                result = subprocess.run([sys.executable, "-B", "-c", child, 'import sys; assert sys.argv[1:] == ["--print-bin-path"]; ' + tool],
                                        env=env, capture_output=True, encoding="utf-8")
                self.assertEqual(result.returncode, 0 if accepted else 1, result.stderr)
                self.assertIn(diagnostic, result.stderr)
                self.assertNotIn("Traceback", result.stderr)
                if accepted:
                    self.assertIn("compiler " + sys.executable, result.stdout)
                else:
                    self.assertEqual(result.stdout, "")

    def test_utf8_tool_output_is_read_under_a_windows_code_page(self):
        message = "theme key \u201caccent\u201d is unknown"
        script = f"import sys; sys.stdout.buffer.write({message.encode()!r})"
        with patch("subprocess.run", on_a_windows_code_page):
            self.assertEqual(verify.run([sys.executable, "-c", script]), (0, message))

    def test_problems_a_pipe_cannot_encode_are_escaped(self):
        tool = 'import sys; sys.stdout.buffer.write("no \\u2192 shot".encode())'
        child = f"""import runpy, sys
scope = runpy.run_path({str(Path(__file__).with_name("verify"))!r})["main"].__globals__
scope["matrix"] = lambda: ({{}}, {{}})
scope["use_desktop_runner"] = lambda: False
scope["verify_all"] = lambda *_: {{"builtin": [scope["run"]([sys.executable, "-c", {tool!r}])[1]]}}
sys.argv = ["verify", "builtin"]
scope["main"]()
"""
        environment = dict(os.environ, PYTHONIOENCODING="cp1252", PYTHONUTF8="0", LOOM_BIN=sys.executable)
        result = subprocess.run([sys.executable, "-B", "-c", child], env=environment, capture_output=True)
        self.assertEqual(result.stdout.splitlines(), [b"no \\u2192 shot", b"builtin: FAILED"], result.stderr)


class MatrixTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.folder = self.root / "packages/Feature/Sources/Feature/Loom"
        self.prelude = self.root / verify.coverage["PRELUDE"]
        self.prelude.parent.mkdir(parents=True)
        self.prelude.write_text(PRELUDE)
        (self.prelude.parent / "TelegramLibraries.json").write_text("{}")
        registry = dict.fromkeys(["Label", "Icon", "Surface", "Separator"])
        settings = patch.multiple(verify, ROOT=self.root, GOLDENS=self.root / "goldens", CONTRACTS=registry)
        settings.start()
        self.addCleanup(settings.stop)
        runner = patch.dict(os.environ, LOOM_DESKTOP_BIN="")
        runner.start()
        self.addCleanup(runner.stop)

    @patch.object(platform, "mac_ver", return_value=("15.4", (), ""))
    def test_partial_update_does_not_relabel_other_versions(self, _):
        path = verify.golden_path("child")
        path.parent.mkdir(parents=True, exist_ok=True)
        old = {"one/a": "old", "two/b": "keep"}
        path.write_text(json.dumps({"macOS": "14", "shots": old}))
        before = path.read_bytes()
        shots = {"one/a": "new"}
        errors = verify.compare("child", True, None, [], {}, shots, {"one"})
        self.assertTrue(any("--update" in error for error in errors))
        self.assertEqual(path.read_bytes(), before)
        self.assertEqual(verify.compare("child", True, None, [], {}, old), [])
        self.assertEqual(verify.compare("child", True, None, [], {}, shots, {"one"}), [])
        recorded = json.loads(path.read_text())
        self.assertEqual(recorded["macOS"], "15")
        self.assertEqual(recorded["shots"], {"one/a": "new", "two/b": "keep"})

    def screen(self, name, source, folder=None):
        file = (folder or self.folder) / (name + ".loom")
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(source)
        return file

    def screens(self):
        screens, _ = verify.matrix()
        return screens

    def test_build_output_is_relative_to_the_checkout(self):
        root = self.root / ".build/checkout"
        folder = root / self.folder.relative_to(self.root)
        prelude = root / self.prelude.relative_to(self.root)
        prelude.parent.mkdir(parents=True)
        prelude.write_text(PRELUDE)
        page = self.screen("account", 'Label("Account")', folder)
        self.screen("account.test", 'Label("Test")', folder)
        self.screen("account.mock", 'Label("Mock")', folder)
        self.screen("generated", 'Label("Output")', folder / ".build/derived")
        with patch.object(verify, "ROOT", root):
            screens, modules = verify.matrix()
            self.assertEqual(screens, {page: ("Label",)})
            self.assertEqual(verify.screen_ids(), {"account"})
            self.assertEqual(verify.reached_screens(list(screens), modules, [page]), [page])

    def test_direct_and_nested_are_sorted_and_unique(self):
        other = self.screen("z", 'Icon ()\nIcon()\nLabel /* gap */ ("x")')
        nested = self.screen("a", 'component Local() { if true { Page() } }\nLocal()')
        self.assertEqual(list(self.screens().items()), [
            (nested, ("Label", "Surface")), (other, ("Icon", "Label"))
        ])

    def test_contract_implementation_can_call_another_contract(self):
        self.prelude.write_text(PRELUDE.replace("Rect()", "Icon()"))
        file = self.screen("line", "Separator()")
        self.assertEqual(self.screens(), {file: ("Icon", "Separator")})

    def test_module_scope_plain_and_qualified_imports(self):
        self.screen("parts/icons", "component Cell() { Icon() }")
        self.screen("parts/rows", 'import "./icons.loom"\nexport component Body() { Cell() }')
        self.screen("labels", "component Cell() { Row() }\ncomponent Spare() { Separator() }")
        file = self.screen("page", '''import rows from "./parts/rows.loom"
import "./labels.loom"
import labels from "./labels.loom"
VStack { rows.Body() Cell() labels.Cell() }''')
        self.screen("empty", 'import "./labels.loom"\nText("empty")')
        self.assertEqual(self.screens(), {file: ("Icon", "Label")})

    def test_relative_import_from_a_windows_document(self):
        folder = PureWindowsPath("C:/repo/Feature/Loom")
        page = verify.Document(folder / "page.loom", 'import "./parts/icons.loom"')
        icons = verify.Document(folder / "parts/icons.loom", "component Cell() { Icon() }")
        with patch.object(verify, "Path", PureWindowsPath):
            page.link({icons.file: icons})
        self.assertEqual(page.imported["Cell"], (icons, "Cell"))

    def test_host_modules_resolve_from_the_telegram_resources(self):
        modules = self.root / verify.coverage["HOST_MODULES"]
        self.screen("dates", "func short(t) = str(t)\ncomponent Stamp() { Icon() }", modules)
        file = self.screen("page", 'import dates from "telegram:dates"\nVStack { Text(dates.short(1)) dates.Stamp() Row() }')
        self.assertEqual(self.screens(), {file: ("Icon", "Label")})
        self.screen("missing", 'import "telegram:absent"\nRow()')
        with self.assertRaisesRegex(ValueError, "unresolved import telegram:absent"):
            self.screens()

    def test_changed_paths_from_a_subdirectory_reach_the_screen(self):
        page = self.screen("account", "Page()")
        self.screen("other", "Page()")
        screens, modules = verify.matrix()
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(self.root / "packages")
        local = page.relative_to(Path.cwd())
        for path in (local, page.relative_to(self.root), local.with_suffix(".test.loom")):
            self.assertEqual(verify.reached_screens(screens, modules, [path]), [page])

    def test_changed_host_module_reaches_direct_and_transitive_importers(self):
        folder = self.root / verify.coverage["HOST_MODULES"]
        dates = self.screen("dates", "component Stamp() { Icon() }", folder)
        self.screen("rows", 'import "telegram:dates"\ncomponent Entry() { Stamp() }', folder)
        direct = self.screen("a", 'import "telegram:dates"\nStamp()')
        indirect = self.screen("b", 'import rows from "telegram:rows"\nrows.Entry()')
        other = self.screen("c", "Icon()")
        screens, modules = verify.matrix()
        for path in (dates, dates.relative_to(self.root), folder / "dates.test.loom"):
            self.assertEqual(verify.reached_screens(screens, modules, [path]), [direct, indirect])
        for path in (folder / "missing.loom", self.prelude):
            self.assertEqual(verify.reached_screens(screens, modules, [dates, path]), [direct, indirect, other])

    def test_unused_declarations_strings_comments_and_non_views(self):
        self.screen("text", r'''let title = "Label(\"test\") and \(str("Icon()"))"
let raw = """Separator()"""
// Surface { Icon() }
/* Label("x") */
component Spare() { Page() }
func status() = model.Icon()
Text(title).onTap { emit("Separator()") }''')
        self.screen("local", 'component Row() { Text("local") }\nRow()')
        self.screen("unused.test", "Icon()")
        self.screen("unused.mock", "Icon()")
        self.screen("ignored", "Icon()", self.folder / ".build")
        self.assertEqual(self.screens(), {})

    def test_shared_and_cyclic_edges_terminate(self):
        self.screen("one", 'import "./two.loom"\ncomponent A() { B() Row() }')
        self.screen("two", 'import "./one.loom"\ncomponent B() { A() Icon() }')
        file = self.screen("page", 'import "./one.loom"\nVStack { A() A() Row() }')
        self.assertEqual(self.screens(), {file: ("Icon", "Label")})

    def test_invalid_inputs_fail_closed(self):
        for source, reason in [
            ("Page {", "broken.loom:1:"),
            ('import "./missing.loom"\nRow()', "unresolved import"),
            ("component Icon() { Text(1) }\nIcon()", "shadows contracts Icon"),
        ]:
            with self.subTest(source=source):
                self.screen("broken", source)
                with self.assertRaisesRegex(ValueError, reason):
                    self.screens()

    def test_conflicting_imports_cannot_hide_a_contract(self):
        self.screen("a", "component Cell() { Icon() }")
        self.screen("b", 'component Cell() { Text("x") }')
        self.screen("page", 'import "./a.loom"\nimport "./b.loom"\nCell()')
        with self.assertRaisesRegex(ValueError, "ambiguous component Cell"):
            self.screens()

    def test_share_target_can_reuse_the_same_document(self):
        source = self.screen("shared", "Icon()")
        link = self.folder.parent.parent / "Share/Loom"
        link.parent.mkdir()
        link.symlink_to(self.folder, target_is_directory=True)
        self.assertEqual(self.screens(), {source: ("Icon",)})

    def test_duplicate_screen_ids_cannot_overwrite_shots(self):
        self.screen("same", "Page()")
        self.screen("same", "Icon()", self.root / "packages/Other/Sources/Loom")
        with self.assertRaisesRegex(ValueError, "duplicate screen id"):
            self.screens()

    def test_qualified_import_does_not_shadow_prelude(self):
        self.screen("other", "component Row() { Icon() }")
        plain = self.screen("plain", 'import parts from "./other.loom"\nRow()')
        qualified = self.screen("qualified", 'import parts from "./other.loom"\nparts.Row()')
        self.assertEqual(self.screens(), {plain: ("Label",), qualified: ("Icon",)})

    @patch.object(platform, "mac_ver", return_value=("15.4", (), ""))
    def test_protection_follows_importer_for_tests_and_shots(self, _):
        folder = self.root / "packages/LoomAppKit/Sources/LoomAppKit/Loom"
        self.screen("part", "component Part() { Page() }", folder)
        protected = self.screen("modal.chrome", 'import "./part.loom"\nPart()', folder)
        ordinary = self.screen("plain", 'import "./part.loom"\nPart()', folder)
        for file in (protected, ordinary):
            file.with_suffix(".test.loom").touch()
            file.with_suffix(".mock.json").touch()
        verify.GOLDENS.mkdir()
        verify.golden_path("child").write_text(json.dumps({"macOS": platform.mac_ver()[0].split(".")[0], "shots": {}}))
        calls = []
        profiles = {}
        modules = self.prelude.parent / "modules"
        modules.mkdir()
        (modules / "shared.loom").touch()

        def run(command, env):
            if "export-profile" not in command:
                action = "test" if "test" in command else "shot"
                prefix = verify.loom_command(action)
                self.assertEqual(command[:len(prefix)], prefix)
                file, *args = command[len(prefix):]
            else:
                binary, action, file, *args = command
                self.assertEqual(binary, "loomc-telegram")
            if action == "export-profile":
                self.assertNotIn("LOOM_DEVELOPER_CLI", env)
                self.assertEqual(env["LOOM_SKIN_SOURCE"], str(self.root / "skins/child"))
                self.assertEqual(env["LOOM_SKIN_STRICT"], "1")
                self.assertNotIn(file, profiles)
                profiles[file] = env.get("LOOM_SKIN_PROTECTED")
                file.mkdir()
                (file / "profile.json").write_text("{}")
                return 0, ""
            self.assertNotIn("LOOM_SKIN_SOURCE", env)
            self.assertNotIn("LOOM_SKIN_PROTECTED", env)
            self.assertEqual(env["LOOM_DEVELOPER_CLI"], "1")
            self.assertIsNone(env.get("LOOM_BIN"))
            profile = args[args.index("--profile") + 1]
            self.assertTrue((profile / "TelegramLibraries.json").is_file())
            self.assertEqual(json.loads((profile / "profile.json").read_text())["modules"],
                             {"telegram:shared": "modules/shared.loom"})
            calls.append((action, file, profiles[profile]))
            if action == "shot":
                self.assertIn("--all", args)
                (Path(args[-1]) / "day.png").write_bytes(b"fixture")
            return 0, ""

        with patch.dict(os.environ, LOOM_BIN="loomc-telegram", LOOM_DEVELOPER_CLI="1", LOOM_SKIN_SOURCE="stale", LOOM_SKIN_PROTECTED="1"):
            with patch.object(verify, "compose", return_value=([], {})), patch.object(verify, "run", side_effect=run):
                problems = verify.verify("child", False, None, self.screens())
        self.assertEqual(len(profiles), 2)
        self.assertTrue(all(not folder.exists() for folder in profiles))
        self.assertCountEqual(calls, [("test", protected, "1"), ("shot", protected, "1"),
                                      ("test", ordinary, None), ("shot", ordinary, None)])
        self.assertEqual(problems, ["child: shot modal.chrome/day.png new", "child: shot plain/day.png new"])

    @patch.object(platform, "mac_ver", return_value=("15.4", (), ""))
    def test_parallel_screens_share_one_profile_in_a_run(self, _):
        for name in ("first", "second", "third"):
            self.screen(name, "Page()").with_suffix(".test.loom").touch()
        exported = []

        def run(command, env):
            if command[:2] == ["loomc-telegram", "export-profile"]:
                profile = command[2]
                profile.mkdir()
                (profile / "profile.json").write_text("{}")
                exported.append(profile)
            else:
                self.assertEqual(command[command.index("--profile") + 1], exported[-1])
                self.assertTrue(exported[-1].parent.is_dir())
            return 0, ""

        with patch.dict(os.environ, LOOM_BIN="loomc-telegram"):
            with patch.object(verify, "compose", return_value=([], {})), patch.object(verify, "run", side_effect=run):
                for jobs in (1, 3):
                    self.assertEqual(verify.verify("child", True, None, self.screens(), jobs), [])
        self.assertEqual(len(set(exported)), 2)
        self.assertEqual(len(exported), 2)
        self.assertFalse(any(folder.parent.exists() for folder in exported))
        screen = next(iter(self.screens()))
        for desktop in ("", "LoomDesktop"):
            with patch.dict(os.environ, LOOM_BIN="loomc-telegram", LOOM_DESKTOP_BIN=desktop), \
                    patch.object(verify, "run", return_value=(0, "")) as builtin:
                self.assertEqual(verify.check_test(screen, "builtin", None, {}), ([], {}))
            command, env = builtin.call_args.args
            self.assertEqual(command, verify.loom_command("test", screen, "--repo", self.root))
            self.assertIsNone(env.get("LOOM_BIN"))

    @patch.object(platform, "mac_ver", return_value=("15.4", (), ""))
    def test_skins_share_one_pool_and_keep_their_own_results(self, _):
        self.screen("plain", "Page()").with_suffix(".mock.loom").touch()
        calls = []

        def compose(skin):
            return (["broken: component.Label: bad"], {}) if skin == "broken" else ([], {"chain": [skin]})

        def run(command, env):
            _, action, file, *args = command
            if action == "export-profile":
                file.mkdir()
                (file / "profile.json").write_text("{}")
                return 0, ""
            profile = Path(args[args.index("--profile") + 1])
            calls.append(profile.parent.name)
            (Path(args[-1]) / "day.png").write_bytes(profile.parent.name.encode())
            return 0, ""

        with patch.dict(os.environ, LOOM_BIN="loomc-telegram"):
            with patch.object(verify, "compose", side_effect=compose), patch.object(verify, "run", side_effect=run):
                results = verify.verify_all(["first", "broken", "second"], True, None, self.screens(), 4)
        self.assertEqual(results, {"first": [], "broken": ["broken: component.Label: bad"], "second": []})
        self.assertCountEqual(calls, ["first", "second"])
        self.assertFalse(verify.golden_path("broken").exists())
        for skin in ("first", "second"):
            recorded = json.loads(verify.golden_path(skin).read_text())
            self.assertEqual(recorded["chain"], [skin])
            self.assertEqual(recorded["shots"], {"plain/day.png": verify.hashlib.sha256(skin.encode()).hexdigest()})

    def test_export_failure_keeps_goldens_and_never_runs_unskinned(self):
        self.screen("plain", "Page()").with_suffix(".mock.loom").touch()
        verify.GOLDENS.mkdir()
        path = verify.golden_path("child")
        path.write_text("original")
        with patch.dict(os.environ, LOOM_BIN="loomc-telegram"):
            with patch.object(verify, "compose", return_value=([], {})), patch.object(verify, "run", return_value=(1, "failed")) as run:
                problems = verify.verify("child", True, None, self.screens())
        self.assertIn("cannot export", problems[0])
        self.assertEqual(run.call_count, 1)
        self.assertEqual(path.read_text(), "original")

    @patch.object(platform, "mac_ver", return_value=("15.4", (), ""))
    def test_reference_profiles_keep_their_own_resources(self, _):
        root = self.root / "prior"
        (root / "skins/child").mkdir(parents=True)
        (root / "skins/child/manifest.json").touch()
        resources = root / self.prelude.parent.relative_to(self.root)
        resources.mkdir(parents=True)
        (resources / "TelegramLibraries.json").write_text("{}")
        for name in ("one", "two"):
            screen = self.screen(name, "Page()")
            screen.with_suffix(".mock.json").touch()
            self.screen(name, "Page()", root / self.folder.relative_to(self.root)).with_suffix(".mock.json").touch()
        profiles = {}
        calls = []

        def run(command, env):
            _, action, file, *args = command
            if action == "export-profile":
                profiles[file] = Path(env["LOOM_SKIN_SOURCE"]).parents[1]
                file.mkdir()
                (file / "profile.json").write_text("{}")
                return 0, ""
            profile = args[args.index("--profile") + 1]
            base = profiles[profile]
            self.assertEqual(base, args[args.index("--repo") + 1])
            self.assertTrue(file.is_relative_to(base))
            if base == root:
                self.assertTrue(Path(env["LOOM_LAYOUT_RESOURCES"]).is_relative_to(root))
            self.assertNotIn("LOOM_SKIN_SOURCE", env)
            calls.append(base)
            (Path(args[-1]) / "day.png").write_bytes(b"fixture")
            (Path(args[-1]) / "day.png.layout").write_text("[]")
            return 0, ""

        with patch.dict(os.environ, LOOM_BIN="loomc-telegram"), patch.object(verify, "base_tree", return_value=root):
            with patch.object(verify, "compose", return_value=([], {})), patch.object(verify, "run", side_effect=run):
                results = verify.verify_all(["child"], True, None, self.screens(), base="beta")
        self.assertEqual(results, {"child": []})
        self.assertCountEqual(profiles.values(), [self.root, root])
        self.assertCountEqual(calls, [self.root, root] * 2)

    @patch.object(platform, "mac_ver", return_value=("15.4", (), ""))
    def test_shot_trees_are_staged_on_the_cache_volume(self, _):
        file = self.screen("plain", "Page()")
        digest = verify.hashlib.sha256(b"fixture").hexdigest()
        cached = verify.tree_cache(digest)
        folders = []

        def run(command, env):
            folder = Path(command[-1])
            folders.append(folder)
            (folder / "day.png").write_bytes(b"fixture")
            (folder / "day.png.json").write_text("[]")
            return 0, ""

        with patch.dict(os.environ, LOOM_BIN="loomc-telegram"), patch.object(verify, "run", side_effect=run):
            self.assertEqual(verify.check_shots(file, "builtin", None, None), ([], {"plain/day.png": digest}))
        self.assertEqual(cached.read_text(), "[]")
        self.assertEqual(folders[0].parent, cached.parent)
        self.assertFalse(folders[0].exists())

    def test_pixel_only_requires_two_trees_and_a_successful_comparison(self):
        before, after = "a" * 64, "b" * 64
        self.assertIn("unavailable", verify.explain_pixels(before, after))
        verify.tree_cache(before).parent.mkdir(parents=True)
        for digest in (before, after):
            verify.tree_cache(digest).write_text("[]")
        with patch.dict(os.environ, LOOM_BIN="loomc-telegram"), patch.object(verify, "run") as run:
            run.return_value = (1, "")
            self.assertIn("failed", verify.explain_pixels(before, after))
            run.return_value = (0, '{"changes":[]}')
            self.assertIn("pixels only", verify.explain_pixels(before, after))
            run.return_value = (0, '{"changes":[{"incomplete":true}]}')
            self.assertIn("incomplete", verify.explain_pixels(before, after))

    @patch.dict(verify.packer, test_contracts=lambda: [])
    @patch.object(platform, "mac_ver", return_value=("15.4", (), ""))
    def test_empty_shot_keeps_goldens(self, _):
        self.screen("plain", "Page()").with_suffix(".mock.loom").touch()
        verify.GOLDENS.mkdir()
        path = verify.golden_path("builtin")
        path.write_text("original")
        with patch.dict(os.environ, LOOM_BIN="loomc-telegram"):
            with patch.object(verify, "run", return_value=(0, "")) as run:
                problems = verify.verify("builtin", True, None, self.screens())
        self.assertNotIn("--profile", run.call_args.args[0])
        self.assertEqual(problems, ["plain: loom shot produced no images"])
        self.assertEqual(path.read_text(), "original")

    def fake_desktop_runner(self):
        runner = self.root / "LoomDesktop.exe"
        runner.write_text("#!/bin/sh\nexit 0\n")
        runner.chmod(0o755)
        return runner

    def test_desktop_runner_reports_failing_document_test_with_skin_screen_and_assertion(self):
        screen = self.screen("plain", "Page()")
        screen.with_suffix(".test.loom").touch()
        runner = self.fake_desktop_runner()
        seen = []

        def run(command, env):
            seen.append((command, env.get("LOOM_HEADLESS")))
            self.assertEqual(command, ["native-bash", str(self.root / "tools/loom/loom"), "test", screen,
                                       "--repo", self.root, "--profile", self.prelude])
            self.assertNotIn("--strings", command)
            return 1, "FAIL assertion expected 1 == 2"

        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner)), patch.object(verify, "run", side_effect=run), \
                patch("native_bash.sys.platform", "win32"), patch("native_bash.bridge_bash", return_value="native-bash"):
            problems, shots = verify.check_test(screen, "tdesktop", None, {False: self.prelude, True: self.prelude})
        self.assertEqual(shots, {})
        self.assertEqual(len(problems), 1)
        self.assertIn("tdesktop/plain", problems[0])
        self.assertIn("expected 1 == 2", problems[0])
        self.assertEqual(seen[0][1], "1")

    def test_desktop_runner_reports_unavailable_runner(self):
        screen = self.screen("plain", "Page()")
        screen.with_suffix(".test.loom").touch()
        screen.with_suffix(".mock.loom").touch()
        missing = self.root / "missing-LoomDesktop"
        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(missing)), patch.object(verify, "run", return_value=(0, "")) as run:
            test_errors, _ = verify.check_test(screen, "builtin", None, {})
            shot_errors, _ = verify.check_shots(screen, "builtin", None, {})
        self.assertEqual(test_errors, [])
        self.assertEqual(run.call_args.args[0], verify.loom_command("test", screen, "--repo", self.root))
        self.assertTrue(any("LoomDesktop runner is unavailable" in e for e in shot_errors))

    def test_desktop_report_keeps_the_first_failed_assertion_after_runner_output(self):
        screen = self.screen("plain", "Page()")
        runner = self.fake_desktop_runner()
        first = "plain.test.loom:12 Open: expected the menu to be visible"
        last = "plain.test.loom:99 Close: expected the menu to be hidden"
        output = "loading assets\n" * 100 + "1 passed, 3 failed\n" + first + "\nplain.test.loom:30 List: " + "x" * 1000 + "\n" + last
        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner)), patch.object(verify, "run", return_value=(1, output)):
            problems, _ = verify.check_test(screen, "builtin", None, {})
        self.assertIn("1 passed, 3 failed", problems[0])
        self.assertIn(first, problems[0])
        self.assertIn(last, problems[0])
        self.assertNotIn("loading assets", problems[0])

    def test_desktop_runner_captures_day_night_trees_layout_and_detects_regression_and_missing(self):
        screen = self.screen("plain", "Page()")
        screen.with_suffix(".mock.loom").touch()
        themes = self.root / "tools/loom/theme/themes.json"
        themes.parent.mkdir(parents=True, exist_ok=True)
        themes.write_text("{}")
        prior_root = self.root / "prior"
        prior_screen = self.screen("plain", "Page()", prior_root / self.folder.relative_to(self.root))
        prior_screen.with_suffix(".mock.loom").touch()
        prior_prelude = prior_root / verify.coverage["PRELUDE"]
        prior_prelude.parent.mkdir(parents=True, exist_ok=True)
        prior_prelude.write_text(PRELUDE)
        prior_themes = prior_root / "tools/loom/theme/themes.json"
        prior_themes.parent.mkdir(parents=True, exist_ok=True)
        prior_themes.write_text("{}")
        prior_strings = prior_root / "Telegram-Mac/en.lproj/Localizable.strings"
        prior_strings.parent.mkdir(parents=True)
        prior_strings.write_text('"name" = "Before";\n', encoding="utf-16")
        runner = self.fake_desktop_runner()
        seen_themes = []

        def run_changed_layout(command, env):
            if "validate" in command:
                self.assertIn("--json", command)
                is_prior = command[command.index("--repo") + 1] == prior_root
                issues = [] if is_prior else [{"rule": "clipping", "element": "Title", "detail": "overflow", "theme": "dark"}]
                return 0, json.dumps({"ok": True, "findings": issues})
            is_prior = Path(command[1]).is_relative_to(prior_root)
            if is_prior:
                self.assertEqual(command[command.index("--strings") + 1], prior_strings)
            else:
                self.assertNotIn("--strings", command)
            shot = Path(command[command.index("--shot") + 1])
            tree = Path(command[command.index("--tree") + 1])
            theme = command[command.index("--theme") + 1]
            seen_themes.append(theme)
            self.assertTrue(theme.endswith(":Day") or theme.endswith(":Night"), theme)
            shot.write_bytes(f"{theme}-{is_prior}".encode())
            tree.write_text("[]")
            return 0, ""

        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner)), patch.object(verify, "run", side_effect=run_changed_layout):
            problems, shots = verify.check_shots(screen, "builtin", None, {}, reference=(prior_root, {}))
        self.assertEqual(sorted(shots), ["plain/plain-default-dark.png", "plain/plain-default.png"])
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("plain-default-dark", problems[0])
        self.assertIn("clipping", problems[0])
        self.assertTrue(any(t == f"{themes}:Night" for t in seen_themes))

        def run_missing_night(command, env):
            if "validate" in command:
                return 0, "[]"
            theme = command[command.index("--theme") + 1]
            if theme.endswith(":Day"):
                Path(command[command.index("--shot") + 1]).write_bytes(b"png")
            return 0, ""

        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner)), patch.object(verify, "run", side_effect=run_missing_night):
            missing_problems, _ = verify.check_shots(screen, "builtin", None, {})
        self.assertTrue(any("missing or empty image plain-default-dark.png" in p for p in missing_problems), missing_problems)
        self.assertTrue(any("missing or empty tree plain-default.png.json" in p for p in missing_problems), missing_problems)

        def run_unreadable_validate(command, env):
            if "validate" in command:
                return 0, "[warning] GPU fallback active\nnot json"
            Path(command[command.index("--shot") + 1]).write_bytes(b"png")
            return 0, ""

        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner)), patch.object(verify, "run", side_effect=run_unreadable_validate):
            unreadable_problems, _ = verify.check_shots(screen, "builtin", None, {})
        self.assertTrue(any("unreadable output" in p for p in unreadable_problems), unreadable_problems)

    def test_desktop_runner_draws_a_named_skin_with_the_profile_of_the_command_line(self):
        ordinary = self.screen("plain", "Page()")
        protected = self.screen("auth.login", "Page()")
        for screen in (ordinary, protected):
            screen.with_suffix(".test.loom").touch()
        ordinary.with_suffix(".mock.loom").touch()
        strings = self.root / "Telegram-Mac/en.lproj/Localizable.strings"
        strings.parent.mkdir(parents=True)
        strings.write_text('"ok" = "Да";\n', encoding="utf-16")
        (self.prelude.parent / "TelegramLibraries.json").write_text("{}")
        (self.prelude.parent / "modules").mkdir()
        (self.prelude.parent / "modules/shared.loom").touch()
        runner = self.fake_desktop_runner()
        drawn = set()

        def run(command, env):
            if command[:2] == ["loomc-telegram", "export-profile"]:
                command[2].mkdir()
                (command[2] / "profile.json").write_text("{}")
                (command[2] / "prelude.loom").write_text(f"{Path(env['LOOM_SKIN_SOURCE']).name} {env.get('LOOM_SKIN_PROTECTED')}")
                return 0, ""
            option = next(name for name in ("test", "validate", "--shot") if name in command)
            file = command[1] if option == "--shot" else command[command.index(option) + 1]
            if option == "--shot":
                prelude = command[command.index("--prelude") + 1]
            else:
                self.assertEqual(command[:command.index(option) + 1], verify.loom_command(option))
                self.assertEqual(command[command.index("--repo") + 1], self.root)
                prelude = command[command.index("--profile") + 1] / "prelude.loom"
                manifest = json.loads((prelude.parent / "profile.json").read_text())
                self.assertEqual(manifest["modules"], {"telegram:shared": "modules/shared.loom"})
            self.assertTrue((prelude.parent / "TelegramLibraries.json").is_file() and (prelude.parent / "modules/shared.loom").is_file())
            drawn.add((option, file, prelude.read_text()))
            self.assertEqual(command.count("--strings"), int(option == "--shot"))
            if option == "--shot":
                self.assertEqual(command[command.index("--strings") + 1], strings)
                command[command.index("--shot") + 1].write_bytes(b"png")
                command[command.index("--tree") + 1].write_text("[]")
            return 0, "[]"

        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner), LOOM_BIN="loomc-telegram"), \
                patch.object(verify, "compose", return_value=([], {})), patch.object(verify, "run", side_effect=run):
            problems = verify.verify("tdesktop", False, None, self.screens())
        self.assertEqual(problems, [])
        self.assertEqual(drawn, {("test", protected, "tdesktop 1"), *((option, ordinary, "tdesktop None") for option in ("test", "validate", "--shot"))})

    def test_relative_desktop_runner_keeps_the_directory_it_was_found_in(self):
        relative = str(Path("bin") / "LoomDesktop")
        with patch.dict(os.environ, LOOM_DESKTOP_BIN=relative), patch("shutil.which", return_value=relative):
            self.assertEqual(verify.desktop_runner_path(), Path.cwd() / relative)

    def test_desktop_runner_is_found_by_the_name_the_system_gives_it(self):
        executable = str(self.root / "LoomDesktop.exe")
        environment = dict(os.environ, LOOM_BIN="loomc-telegram")
        environment.pop("LOOM_DESKTOP_BIN", None)
        with patch.dict(os.environ, environment, clear=True), \
                patch("shutil.which", side_effect=lambda name: executable if name == "LoomDesktop" else None):
            with patch.object(platform, "mac_ver", return_value=("", (), "")):
                self.assertTrue(verify.use_desktop_runner())
            self.assertEqual(verify.desktop_runner_path(), Path(executable))

    def test_desktop_runner_is_found_where_package_cargo_and_swift_put_it(self):
        kit = self.root / "packages/Loom/Devkit"
        folders = ("desktop/dist/LoomDesktop", "gpui/target/release", "gpui/target/debug", "desktop/.build/release", "desktop/.build/debug")
        built = [kit / folder / ("LoomDesktop.exe" if os.name == "nt" else "LoomDesktop") for folder in folders]
        environment = {name: value for name, value in os.environ.items() if name != "LOOM_DESKTOP_BIN"}
        with patch.dict(os.environ, environment, clear=True), patch.object(verify, "ROOT", self.root):
            for count in range(1, len(built) + 1):
                present = {str(path) for path in built[-count:]}
                with patch("shutil.which", side_effect=lambda name: name if name in present else None):
                    self.assertEqual(verify.desktop_runner_path(), built[-count])

    def test_desktop_runner_uses_the_configured_cargo_target_directory(self):
        cargo = self.root / "cargo output"
        name = "LoomDesktop.exe" if os.name == "nt" else "LoomDesktop"
        with patch.dict(os.environ, LOOM_DESKTOP_BIN="", CARGO_TARGET_DIR=str(cargo), PATH=""):
            for profile in ("debug", "release"):
                runner = cargo / profile / name
                runner.parent.mkdir(parents=True)
                runner.touch(mode=0o755)
                with self.subTest(profile=profile):
                    self.assertEqual(verify.desktop_runner_path(), runner)

    def test_mock_scenarios_parses_mock_loom_and_keeps_default_for_both_formats(self):
        loom_screen = self.screen("peerinfo.contact", "Page()")
        loom_screen.with_suffix(".mock.loom").write_text('scenario "contact" {}\nscenario "compact" {}\n')
        self.assertEqual(verify.mock_scenarios(loom_screen), ["default", "contact", "compact"])
        json_screen = self.screen("settings.main", "Page()")
        json_screen.with_suffix(".mock.json").write_text(json.dumps({"scenarios": {"compact": {}, "empty": {}}}))
        self.assertEqual(verify.mock_scenarios(json_screen), ["default", "compact", "empty"])

    def test_desktop_shots_follow_loom_blocks_instead_of_lines(self):
        screen = self.screen("plain", "Page()")
        screen.with_suffix(".mock.loom").write_text(
            '\ufeffscenario "start" {} scenario /* name */ "compact" {}\n'
            '/*\nscenario "comment" {}\n*/\n'
            'scenario "default" { strings(text: """\nscenario "literal" {}\n""") }\n'
            'scenario "café" {}', encoding="utf-8")
        runner = self.fake_desktop_runner()
        validated = []

        def run(command, env):
            if "validate" in command:
                validated.append(command[command.index("--scenario") + 1] if "--scenario" in command else "default")
                return 0, "[]"
            command[command.index("--shot") + 1].write_bytes(b"image")
            command[command.index("--tree") + 1].write_text("[]")
            return 0, ""

        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner)), patch.object(verify, "run", side_effect=run):
            errors, shots = verify.check_shots(screen, "builtin", None, {})
        self.assertEqual(errors, [])
        self.assertEqual(validated, ["default", "start", "compact", "café"])
        self.assertEqual(len(shots), 8)

    def test_mock_names_keep_quoted_and_raw_strings(self):
        screen = self.screen("plain", "Page()")
        screen.with_suffix(".mock.loom").write_text('scenario "say \\"hi\\"" {} scenario """\nraw""" {}')
        self.assertEqual(verify.mock_scenarios(screen), ["default", 'say "hi"', "raw"])

    def test_malformed_mock_blocks_stop_desktop_shots(self):
        screen = self.screen("plain", "Page()")
        runner = self.fake_desktop_runner()
        for invalid in ('scenario "other" {', 'scenario "default" {}', 'scenario """\n""" {}', 'scenario 42 {}'):
            with self.subTest(invalid=invalid), patch.object(verify, "run") as run_mock:
                screen.with_suffix(".mock.loom").write_text('scenario "default" {}\n' + invalid)
                errors = verify.run_desktop_shots(runner, screen, "builtin", {}, self.root / "shots", self.root)
                self.assertEqual(len(errors), 1)
                self.assertIn("plain.mock.loom:2:", errors[0])
                run_mock.assert_not_called()

    def test_desktop_runner_never_overwrites_macos_goldens(self):
        path = verify.golden_path("builtin")
        path.parent.mkdir(parents=True, exist_ok=True)
        original = json.dumps({"macOS": "15", "shots": {"plain/day.png": "abc"}})
        path.write_text(original)
        runner = self.fake_desktop_runner()
        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner)), patch.object(platform, "mac_ver", return_value=("", (), "")):
            errors = verify.compare("builtin", True, None, [], {}, {"plain/day.png": "def"})
        self.assertTrue(any("--update" in e for e in errors))
        self.assertEqual(path.read_text(), original)
        with patch.dict(os.environ, {}, clear=False), patch.object(platform, "mac_ver", return_value=("", (), "")):
            os.environ.pop("LOOM_DESKTOP_BIN", None)
            errors_non_mac = verify.compare("builtin", True, None, [], {}, {"plain/day.png": "def"})
        self.assertTrue(errors_non_mac)
        self.assertEqual(path.read_text(), original)
        missing_path = verify.golden_path("missing")
        with patch.dict(os.environ, {}, clear=False), patch.object(platform, "mac_ver", return_value=("", (), "")):
            os.environ.pop("LOOM_DESKTOP_BIN", None)
            self.assertTrue(verify.compare("missing", True, None, [], {}, {"plain/day.png": "def"}))
        self.assertFalse(missing_path.exists())
        corrupt = "{not json"
        path.write_text(corrupt)
        with patch.dict(os.environ, {}, clear=False), patch.object(platform, "mac_ver", return_value=("", (), "")):
            os.environ.pop("LOOM_DESKTOP_BIN", None)
            self.assertTrue(verify.compare("builtin", True, None, [], {}, {"plain/day.png": "def"}))
        self.assertEqual(path.read_text(), corrupt)

    def test_desktop_does_not_replace_a_good_tree_with_an_unreadable_one(self):
        screen = self.screen("plain", "Page()")
        runner = self.fake_desktop_runner()
        path = verify.tree_cache(verify.hashlib.sha256(b"night").hexdigest())
        path.parent.mkdir(parents=True)
        path.write_text('[{"id":"previous"}]')

        def run(command, env):
            if "validate" in command:
                return 0, "[]"
            shot = command[command.index("--shot") + 1]
            dark = shot.stem.endswith("-dark")
            shot.write_bytes(b"night" if dark else b"day")
            command[command.index("--tree") + 1].write_bytes(data if dark else b"[]")
            return 0, ""

        with patch.dict(os.environ, LOOM_DESKTOP_BIN=str(runner)), patch.object(verify, "run", side_effect=run):
            for data in (b'[{"id":', b'{}', b'[null]', b'\xff', b''):
                with self.subTest(data=data):
                    problems, _ = verify.check_shots(screen, "builtin", None, {})
                    self.assertEqual(len(problems), 1)
                    self.assertIn("plain-default-dark.png.json", problems[0])
                    self.assertEqual(path.read_text(), '[{"id":"previous"}]')
        self.assertEqual(verify.tree_cache(verify.hashlib.sha256(b"day").hexdigest()).read_text(), "[]")

    def test_desktop_runner_rejects_colliding_scenario_shots(self):
        screen = self.screen("plain", "Page()")
        screen.with_suffix(".mock.loom").write_text('scenario "default-dark" {}\n')
        runner = self.fake_desktop_runner()
        with patch.object(verify, "run") as run_mock:
            errors = verify.run_desktop_shots(runner, screen, "builtin", {}, self.root / "shots", self.root)
        self.assertTrue(any("conflicting scenario shot names" in e for e in errors), errors)
        run_mock.assert_not_called()

    def test_duplicate_skin_arguments_are_verified_once(self):
        with patch.object(sys, "argv", ["verify", "tdesktop", "builtin", "tdesktop", "--jobs", "1"]), \
                patch.object(verify, "matrix", return_value=({}, {})), \
                patch.object(verify, "is_skin", return_value=True), \
                patch.object(verify, "use_desktop_runner", return_value=True), \
                patch.object(verify, "desktop_runner_path", return_value=Path("/usr/bin/true")), \
                patch.dict(os.environ, {"LOOM_BIN": "/usr/bin/true"}), \
                patch.object(verify, "verify_all", return_value={"tdesktop": [], "builtin": []}) as verify_mock:
            with self.assertRaises(SystemExit) as exited:
                verify.main()
        self.assertEqual(exited.exception.code, 0)
        self.assertEqual(verify_mock.call_args.args[0], ["tdesktop", "builtin"])


if __name__ == "__main__":
    unittest.main()
