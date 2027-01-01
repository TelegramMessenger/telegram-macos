import json
import os
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch


REPO_ROOT = Path(__file__).resolve().parents[2]
packer = runpy.run_path(str(REPO_ROOT / "skins/pack.py"))


class WatchTests(unittest.TestCase):
    def test_atomic_reload_recovers_after_a_partial_save_and_skips_unchanged_sources(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            manifest = folder / "skin.json"
            manifest.write_text("{}")
            component = folder / "components" / "Title.loom"
            component.parent.mkdir()
            component.write_text("component Title() {}")
            output = folder / "preview.tgskin"
            revisions = []

            def next_save(_):
                revisions.append(output.stat().st_ino)
                if len(revisions) == 1:
                    manifest.write_text("{")
                elif len(revisions) == 2:
                    manifest.write_text("{}")
                elif len(revisions) == 3:
                    component.write_text("component Title() { Spacer() }")
                else:
                    raise KeyboardInterrupt

            with patch("time.sleep", next_save), patch("builtins.print"), self.assertRaises(KeyboardInterrupt):
                packer["watch"](folder, output)
            self.assertEqual(revisions[:3], [revisions[0]] * 3)
            self.assertNotEqual(revisions[0], revisions[-1])
            self.assertEqual(json.loads(output.read_bytes())["components"]["Title"], component.read_text())


class IconTests(unittest.TestCase):
    def test_icons_folder_packs_svg_sources_by_name_over_inline_icons(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            (folder / "skin.json").write_text(json.dumps({"icons": {"Icon_SearchField": "<svg/>", "composeNewChat": "<svg id='inline'/>"}}))
            (folder / "icons").mkdir()
            (folder / "icons" / "Icon_SearchField.svg").write_text("<svg id='file'/>")
            (folder / "icons" / "notes.txt").write_text("skip")
            package = json.loads(packer["pack"](folder))
            self.assertEqual(package["icons"], {"Icon_SearchField": "<svg id='file'/>", "composeNewChat": "<svg id='inline'/>"})


splitter = runpy.run_path(str(Path(__file__).resolve().parents[2] / "skins/split.py"))


class LayoutTests(unittest.TestCase):
    def test_failed_split_does_not_shadow_edits_or_block_retry(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            source = folder / "skin.json"
            skin = {"manifest": {"id": "sample"}, "screens": {"welcome": 'Text("old")\n'},
                    "replacements": {"header": "Spacer()\n"}, "components": {"Badge": "component Badge() {}\n"}}
            source.write_text(json.dumps(skin))
            badge = folder / "components" / "Badge.loom"
            badge.parent.mkdir()
            badge.write_text('component Badge() { Text("custom") }\n')
            before = badge.read_bytes()

            with self.assertRaisesRegex(ValueError, "inline Badge"):
                splitter["split"](folder)
            self.assertEqual(source.read_text(), json.dumps(skin))
            self.assertEqual(badge.read_bytes(), before)

            del skin["components"]
            skin["screens"]["welcome"] = 'Text("edited")\n'
            source.write_text(json.dumps(skin))
            self.assertEqual(packer["package"](folder)["screens"], skin["screens"])
            self.assertFalse((folder / "replacements").exists())
            expected = packer["pack"](folder)
            splitter["split"](folder)
            self.assertEqual(packer["pack"](folder), expected)

    def test_split_restores_original_after_repack_failure(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            source = folder / "skin.json"
            source.write_text(json.dumps({"manifest": {"id": "sample"}, "replacements": {"header": "Spacer()\n"}}))
            original = source.read_bytes()
            with patch.dict(splitter["packer"], pack=Mock(side_effect=[b"original", OSError("read failed")])):
                with self.assertRaisesRegex(OSError, "read failed"):
                    splitter["split"](folder)
            self.assertEqual(list(folder.iterdir()), [source])
            self.assertEqual(source.read_bytes(), original)

    def test_split_preserves_an_existing_backup(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            source = folder / "skin.json"
            source.write_text('{"manifest": {"id": "sample"}}')
            backup = folder / "skin.json.split"
            backup.write_bytes(b"previous")
            with self.assertRaisesRegex(ValueError, "skin.json.split already exists"):
                splitter["split"](folder)
            self.assertTrue(source.exists())
            self.assertEqual(backup.read_bytes(), b"previous")

    def test_split_folder_packs_like_the_one_file_skin_and_derives_contracts(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root) / "sample"
            (folder / "components").mkdir(parents=True)
            (folder / "components" / "Label.loom").write_text("component Label(text) {\n    Text(text)\n}\n")
            (folder / "drawer.loom").write_text("Text(\"drawer\")\n")
            skin = {"formatVersion": 2, "manifest": {"id": "sample", "contracts": {"Label": 1}},
                    "theme": {"icons": {"a": "accent"}}, "slots": {"chatList.leading": "drawer"},
                    "style": {"tokens": {"rowInset": 8}, "day": {"accent": "#111111"}, "night": {"accent": "#222222", "text": "#FFFFFF"},
                              "palette": {"day": {"link": "#333333"}, "night": {"link": "#444444"}}, "menu": {"day": {"background": "#FFFFFF"}}}}
            (folder / "skin.json").write_text(json.dumps(skin))
            original = packer["pack"](folder)
            splitter["split"](folder)
            self.assertFalse((folder / "skin.json").exists())
            self.assertEqual(packer["pack"](folder), original)
            self.assertNotIn("contracts", json.loads((folder / "manifest.json").read_text()))
            self.assertEqual(json.loads((folder / "palette.json").read_text())["loom"]["text"], {"night": "#FFFFFF"})
            self.assertEqual(packer["check"](folder), [])

    def test_multiline_block_comments_keep_line_depths_aligned(self):
        problems = lambda text: "\n".join(packer["format_problems"](Path("Card.loom"), text, True))
        self.assertEqual(problems("component Card() {\n    /*\n    note\n    */\n    VStack {\n        Text(\"hi\")\n    }\n}\n"), "")
        self.assertEqual(problems("/*\nheader\n*/\ncomponent Card() {\n    Spacer()\n}\n"), "")
        self.assertIn("indent line 5", problems("component Card() {\n    /*\n    note\n    */\nText(\"unindented\")\n}\n"))
        for trailing in ["/* extra */ component Other() {\n}\n", "/*\nheader\n*/ component Other() {\n}\n"]:
            self.assertIn("declare exactly one component named Card", problems("component Card() {\n    Spacer()\n}\n" + trailing))

    def test_comment_markers_inside_nested_strings_are_not_comments(self):
        nested = 'component Card() {\n    Text("\\(kind == "image/*" ? "a" : "b")")\n}\ncomponent Other() {\n}\n'
        self.assertIn("declare exactly one component named Card", "\n".join(packer["format_problems"](Path("Card.loom"), nested, True)))

    def test_indented_declarations_are_still_refused(self):
        indented = "    component Card() {\n        Spacer()\n    }\n"
        self.assertIn("declare exactly one component named Card", "\n".join(packer["format_problems"](Path("Card.loom"), indented, True)))

    def test_check_refuses_unformatted_components(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            (folder / "manifest.json").write_text('{"id": "sample"}')
            components = folder / "components"
            components.mkdir()
            (components / "Label.loom").write_text("component Label(text) {\nText(text)\n}\n")
            (components / "Icon.loom").write_text("component Glyph(name) {\n    Image(name)\n}\n")
            (components / "Row.loom").write_text("component Row(title) { " + "Text(title).padding(4) " * 12 + "}\n")
            (components / "Gap.loom").write_text("component Gap() {\n    Spacer() \n}")
            problems = "\n".join(packer["check"](folder))
            self.assertIn("Label.loom: indent line 2", problems)
            self.assertIn("Icon.loom: declare exactly one component named Icon", problems)
            self.assertIn("Row.loom: split the", problems)
            self.assertIn("Gap.loom: end the file", problems)
            self.assertIn("Gap.loom: remove trailing whitespace", problems)

    def test_official_packing_rewrites_only_changed_archives_and_drops_stale_signatures(self):
        with tempfile.TemporaryDirectory() as root:
            output = Path(root)
            data = b"{}\n"
            archive = output / "sample.tgskin"
            packer["publish"](archive, data)
            signature = output / "sample.tgskin.sig"
            signature.write_bytes(b"x")
            self.assertFalse(packer["refresh"](archive, data))
            self.assertTrue(signature.exists())
            self.assertTrue(packer["refresh"](archive, b"[]\n"))
            self.assertFalse(signature.exists())

    def test_failed_refresh_keeps_the_signed_archive_and_removes_the_temporary_file(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            archive = folder / "sample.tgskin"
            signature = folder / "sample.tgskin.sig"
            archive.write_bytes(b"old")
            signature.write_bytes(b"signature")
            with patch("os.replace", side_effect=PermissionError("busy")), self.assertRaisesRegex(PermissionError, "busy"):
                packer["refresh"](archive, b"new")
            self.assertEqual(archive.read_bytes(), b"old")
            self.assertEqual(signature.read_bytes(), b"signature")
            self.assertEqual(set(folder.iterdir()), {archive, signature})

    def test_write_failure_removes_the_unfinished_archive(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            stream = tempfile.NamedTemporaryFile(dir=folder, delete=False)
            with patch("tempfile.NamedTemporaryFile", return_value=stream), patch.object(stream, "write", side_effect=OSError("disk full")):
                with self.assertRaisesRegex(OSError, "disk full"):
                    packer["publish"](folder / "preview.tgskin", b"new")
            self.assertEqual(list(folder.iterdir()), [])

    def test_non_contract_components_add_no_contracts_map(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            (folder / "manifest.json").write_text('{"id": "sample"}')
            (folder / "components").mkdir()
            (folder / "components" / "SectionGap.loom").write_text("component SectionGap() {\n    Spacer()\n}\n")
            self.assertNotIn("contracts", packer["package"](folder)["manifest"])


class CompiledTests(unittest.TestCase):
    def run_compile(self, folder, cli, tool=None):
        scope = packer["compile_official"].__globals__
        with patch.dict(scope, {"root": folder / "skins", "loom": cli, "info_plist": folder / "Info.plist"}), patch("builtins.print") as printed:
            packer["compile_official"](folder / "bundle", folder / "cache", tool)
        return [" ".join(map(str, call.args)) for call in printed.call_args_list]

    def make(self, root):
        folder = Path(root)
        (folder / "Info.plist").write_bytes(b'<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleVersion</key><string>7</string></dict></plist>')
        for name, abstract in (("base", True), ("desk", False)):
            skin = folder / "skins" / name
            skin.mkdir(parents=True)
            (skin / "skin.json").write_text(json.dumps({"manifest": {"id": name, "abstract": abstract}}))
        bundle = folder / "bundle"
        bundle.mkdir()
        (bundle / "base.tgskin").write_text("base")
        (bundle / "desk.tgskin").write_text("desk")
        (bundle / "gone.compiled").write_text("old")
        log = folder / "calls"
        binary = folder / "loomc"
        binary.write_text(f'#!/bin/sh\necho "$@" >> "{log}"\nwhile [ "$#" -gt 0 ]; do if [ "$1" = --emit ]; then echo compiled > "$2"; fi; shift; done\n')
        binary.chmod(0o755)
        cli = folder / "loom"
        cli.write_text(f'#!/bin/sh\n[ "$LOOM_CLI_NO_BUILD" = 1 ] || exit 9\necho "{binary}"\n')
        cli.chmod(0o755)
        return folder, cli, log

    def test_emits_each_selectable_skin_once_and_reuses_the_cache(self):
        with tempfile.TemporaryDirectory() as root:
            folder, cli, log = self.make(root)
            self.run_compile(folder, cli)
            self.assertEqual(sorted(path.name for path in (folder / "bundle").glob("*.compiled")), ["desk.compiled"])
            self.assertEqual((folder / "bundle" / "desk.compiled").read_text(), "compiled\n")
            self.assertEqual(len(log.read_text().splitlines()), 1)
            self.assertIn("--build 7", log.read_text())
            self.run_compile(folder, cli)
            self.assertEqual(len(log.read_text().splitlines()), 1)
            (folder / "bundle" / "desk.tgskin").write_text("desk 2")
            self.run_compile(folder, cli)
            self.assertEqual(len(log.read_text().splitlines()), 2)

    def test_a_named_tool_compiles_without_asking_the_loom_cli(self):
        with tempfile.TemporaryDirectory() as root:
            folder, _, log = self.make(root)
            self.run_compile(folder, folder / "missing", folder / "loomc")
            self.assertEqual([path.name for path in (folder / "bundle").glob("*.compiled")], ["desk.compiled"])
            self.assertEqual(len(log.read_text().splitlines()), 1)

    def test_packing_without_a_compiler_removes_an_older_compiled_skin(self):
        with tempfile.TemporaryDirectory() as root:
            stale = Path(root) / "tdesktop.compiled"
            stale.write_text("old")
            subprocess.run([sys.executable, "-B", str(REPO_ROOT / "skins/pack.py"), "--official", "--output", root], check=True)
            self.assertFalse(stale.exists())
            self.assertTrue((Path(root) / "tdesktop.tgskin").is_file())

    def test_failed_refresh_does_not_bundle_a_stale_skin_and_is_retried(self):
        for diagnostic in ("compiler interrupted", "desk: refused: invalid skin", "unexpected exit"):
            with self.subTest(diagnostic=diagnostic), tempfile.TemporaryDirectory() as root:
                folder, cli, log = self.make(root)
                mode = folder / "mode"
                (folder / "loomc").write_text(
                    f'#!/bin/sh\necho call >> "{log}"\n'
                    f'if [ -f "{mode}" ]; then cat "{mode}"; '
                    f'if grep -q refused "{mode}"; then echo partial > "$6"; fi; '
                    f'if grep -q unexpected "{mode}"; then echo partial > "$6"; exit 2; fi; exit 1; fi\n'
                    'cat "$2" > "$6"\necho "desk: skipped header: renderer refused input"\nexit 1\n'
                )
                self.run_compile(folder, cli)
                bundle = folder / "bundle"
                output = bundle / "desk.compiled"
                self.assertEqual(output.read_text(), "desk")
                (bundle / "desk.tgskin").write_text("revised")
                mode.write_text(diagnostic)
                lines = self.run_compile(folder, cli)
                self.assertTrue(any("not precompiled" in line for line in lines), lines)
                self.assertFalse(output.exists())
                mode.unlink()
                self.run_compile(folder, cli)
                self.assertEqual(output.read_text(), "revised")
                self.run_compile(folder, cli)
                self.assertEqual(len(log.read_text().splitlines()), 3)

    def test_failed_key_write_cannot_reuse_new_bytes_for_reverted_inputs(self):
        with tempfile.TemporaryDirectory() as root:
            folder, cli, log = self.make(root)
            self.run_compile(folder, cli)
            archive = folder / "bundle/desk.tgskin"
            archive.write_text("revised")
            with patch.object(Path, "write_text", side_effect=OSError("cannot write key")):
                with self.assertRaisesRegex(OSError, "cannot write key"):
                    self.run_compile(folder, cli)
            archive.write_text("desk")
            self.run_compile(folder, cli)
            self.assertEqual(len(log.read_text().splitlines()), 3)

    def test_check_rejects_a_stale_cli_even_with_a_binary_override(self):
        with tempfile.TemporaryDirectory() as root:
            folder, cli, log = self.make(root)
            cli.write_text('#!/bin/sh\n[ "$LOOM_CLI_NO_BUILD" = 1 ] && [ -z "$LOOM_BIN" ] || exit 9\necho "the Loom CLI is out of date" >&2\nexit 3\n')
            scope = packer["validate"].__globals__
            with patch.dict(scope, {"root": folder / "skins", "loom": cli}), patch.dict(os.environ, LOOM_BIN=str(folder / "loomc")):
                problems = packer["validate"]([folder / "skins/desk"])
            self.assertEqual(problems, [f"{folder}/skins/desk: the Loom CLI is out of date"])
            self.assertFalse(log.exists())

    def test_an_out_of_date_cli_is_not_rebuilt_and_leaves_no_compiled_skin(self):
        with tempfile.TemporaryDirectory() as root:
            folder, _, log = self.make(root)
            stale = folder / "stale"
            stale.write_text('#!/bin/sh\necho "the Loom CLI is out of date" >&2\nexit 3\n')
            stale.chmod(0o755)
            lines = self.run_compile(folder, stale)
            self.assertEqual(list((folder / "bundle").glob("*.compiled")), [])
            self.assertFalse(log.exists())
            self.assertTrue(any("out of date" in line for line in lines), lines)


def on_a_windows_code_page(command, run=subprocess.run, **options):
    if options.get("text"):
        options.setdefault("encoding", "cp1252")
    return run(command, **options)


class LoomOutputTests(unittest.TestCase):
    def test_utf8_loom_output_is_read_under_a_windows_code_page(self):
        message = "theme key \u201caccent\u201d is unknown"
        report = json.dumps({"passed": False, "failures": [message]}, ensure_ascii=False)
        script = f"import sys; sys.stdout.buffer.write({report.encode()!r}); sys.exit(1)"
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            (folder / "skin.json").write_text("{}")
            replaced = {"loom_command": lambda *_: [sys.executable, "-c", script], "official_folders": lambda: [], "app_build": lambda: "1"}
            with patch.dict(packer["validate"].__globals__, replaced), patch("subprocess.run", on_a_windows_code_page):
                refused = packer["validate"]([folder])
                failed = packer["test_contracts"]()
        self.assertIn(message, refused[0])
        self.assertIn(message, failed[0])

    def run_piped_to_a_windows_code_page(self, tool, *arguments):
        child = f"""import runpy, subprocess, sys, time
run = subprocess.run
subprocess.run = lambda command, **options: run([sys.executable, "-c", {tool!r}, *command], **options)
def stop(_):
    raise KeyboardInterrupt
time.sleep = stop
sys.argv = ["pack.py", *sys.argv[1:]]
runpy.run_path({str(REPO_ROOT / "skins/pack.py")!r}, run_name="__main__")
"""
        environment = dict(os.environ, PYTHONIOENCODING="cp1252", PYTHONUTF8="0")
        return subprocess.run([sys.executable, "-B", "-c", child, *map(str, arguments)], env=environment, capture_output=True)

    def test_loom_warnings_a_pipe_cannot_encode_are_escaped(self):
        failing_path = 'import sys; sys.stderr.buffer.write("no \\u2192 tool".encode()); sys.exit(1)'
        failing_skin = """import sys
if "--print-bin-path" in sys.argv:
    print(sys.executable)
else:
    sys.stdout.buffer.write("no \\u2192 skin".encode())
    sys.exit(1)
"""
        for tool, warning in ((failing_path, b"no \\u2192 tool"), (failing_skin, b"no \\u2192 skin")):
            with self.subTest(warning=warning), tempfile.TemporaryDirectory() as root:
                result = self.run_piped_to_a_windows_code_page(tool, "--official", "--output", Path(root) / "out", "--compiled", Path(root) / "cache")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(warning, result.stdout)

    def test_watch_errors_a_pipe_cannot_encode_are_escaped(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            (folder / "manifest.json").write_text("{}")
            (folder / "palette.json").write_text(json.dumps({"loom": {"a\u2192b": 1}}))
            result = self.run_piped_to_a_windows_code_page("", folder, "--watch", "--output", folder / "out.tgskin")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(b"loom.a\\u2192b needs day and night values", result.stdout)


class LoomCommandTests(unittest.TestCase):
    def make_cli(self, folder, report, exit_code=0):
        cli = folder / "loom"
        args_log = folder / "args.txt"
        env_log = folder / "skin.txt"
        cli.write_text(
            "#!/bin/sh\n"
            f'printf "%s\\n" "$@" > "{args_log}"\n'
            f'printf "%s\\n" "${{LOOM_SKIN_SOURCE:-}}" > "{env_log}"\n'
            f"printf '%s\\n' '{json.dumps(report)}'\n"
            f"exit {exit_code}\n"
        )
        cli.chmod(0o755)
        return cli, args_log, env_log

    def test_loom_command_uses_bash_only_on_windows(self):
        with patch("sys.platform", "linux"):
            self.assertEqual(packer["loom_command"]("contract-test", "--json"), [str(packer["loom"]), "contract-test", "--json"])
        with patch("sys.platform", "win32"):
            self.assertEqual(packer["loom_command"]("contract-test", "--json"), ["bash", str(packer["loom"]), "contract-test", "--json"])

    def test_contract_test_runs_loom_cli_for_builtin_and_named_skins(self):
        total = len(packer["contract_versions"]())
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            cli, args_log, env_log = self.make_cli(
                folder,
                {"passed": True, "checked": total, "events": 5, "failures": {}, "conditional": {}},
            )
            scope = packer["test_contracts"].__globals__
            with patch.dict(scope, {"loom": cli}), patch("sys.platform", "linux"):
                self.assertEqual(packer["test_contracts"](environment={}), [])
                self.assertEqual(args_log.read_text().splitlines(), ["contract-test", "--json"])
                self.assertEqual(env_log.read_text().strip(), "")

                self.assertEqual(packer["test_contracts"](REPO_ROOT / "skins/tdesktop", environment={}), [])
                self.assertEqual(args_log.read_text().splitlines(), ["contract-test", "--json"])
                self.assertEqual(env_log.read_text().strip(), str((REPO_ROOT / "skins/tdesktop").resolve()))

    def test_contract_failures_and_coverage_gaps_are_reported(self):
        total = len(packer["contract_versions"]())
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            failing, _, _ = self.make_cli(
                folder,
                {"passed": False, "checked": total, "events": 0, "failures": {"Button": ["missing role"]}, "conditional": {}},
                exit_code=1,
            )
            scope = packer["test_contracts"].__globals__
            with patch.dict(scope, {"loom": failing}), patch("sys.platform", "linux"):
                problems = packer["test_contracts"](environment={})
            self.assertEqual(len(problems), 1)
            self.assertIn("contract check failed", problems[0])
            self.assertIn("missing role", problems[0])

            gap_cli, _, _ = self.make_cli(
                folder,
                {"passed": True, "checked": total - 1, "events": 1, "failures": {}, "conditional": {"Button": ["untested branch"]}},
            )
            with patch.dict(scope, {"loom": gap_cli}), patch("sys.platform", "linux"):
                gap_problems = packer["test_contracts"](environment={})
            self.assertIn("builtin: Button: untested branch", gap_problems)
            self.assertIn("builtin: incomplete sample catalog", gap_problems)

    def test_watch_recovers_from_invalid_mapping_type(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            skin = folder / "sample"
            skin.mkdir()
            output = folder / "sample.tgskin"
            (skin / "skin.json").write_text('{"screens": {}}', encoding="utf-8")
            (skin / "home.loom").write_text("VStack {}\n", encoding="utf-8")
            step = {"count": 0}

            def tick(_):
                step["count"] += 1
                if step["count"] == 1:
                    (skin / "skin.json").write_text('{"screens": null}', encoding="utf-8")
                elif step["count"] == 2:
                    (skin / "skin.json").write_text('{"screens": {}}', encoding="utf-8")
                    (skin / "home.loom").write_text("VStack { Text(1) }\n", encoding="utf-8")
                else:
                    raise KeyboardInterrupt

            from types import SimpleNamespace
            with patch.dict(packer["watch"].__globals__, {"time": SimpleNamespace(sleep=tick)}), patch("builtins.print"):
                with self.assertRaises(KeyboardInterrupt):
                    packer["watch"](skin, output)
            self.assertIn("VStack { Text(1) }", json.loads(output.read_text(encoding="utf-8"))["screens"]["home"])

    def test_single_skin_pack_drops_stale_signature(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            skin = folder / "sample"
            skin.mkdir()
            (skin / "skin.json").write_text('{"manifest": {"id": "sample"}}', encoding="utf-8")
            output = folder / "sample.tgskin"
            signature = folder / "sample.tgskin.sig"
            subprocess.run([sys.executable, "-B", str(REPO_ROOT / "skins/pack.py"), str(skin), "--output", str(output)], check=True)
            signature.write_bytes(b"sig")
            subprocess.run([sys.executable, "-B", str(REPO_ROOT / "skins/pack.py"), str(skin), "--output", str(output)], check=True)
            self.assertTrue(signature.exists())
            (skin / "skin.json").write_text('{"manifest": {"id": "sample", "version": 2}}', encoding="utf-8")
            subprocess.run([sys.executable, "-B", str(REPO_ROOT / "skins/pack.py"), str(skin), "--output", str(output)], check=True)
            self.assertFalse(signature.exists())
