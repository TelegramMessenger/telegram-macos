import json
import os
import runpy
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
    def run_compile(self, folder, cli):
        scope = packer["compile_official"].__globals__
        with patch.dict(scope, {"root": folder / "skins", "loom": cli, "info_plist": folder / "Info.plist"}), patch("builtins.print") as printed:
            packer["compile_official"](folder / "bundle", folder / "cache")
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


class DesktopContractTests(unittest.TestCase):
    def make_runner(self, folder, report, exit_code=0):
        runner = folder / "LoomDesktop"
        args_log = folder / "args.txt"
        runner.write_text(
            "#!/bin/sh\n"
            f'printf "%s\\n" "$@" > "{args_log}"\n'
            f"printf '%s\\n' '{json.dumps(report)}'\n"
            f"exit {exit_code}\n"
        )
        runner.chmod(0o755)
        return runner, args_log

    def test_builtin_contract_test_uses_loomdesktop_on_linux(self):
        total = len(packer["contract_versions"]())
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            runner, args_log = self.make_runner(
                folder,
                {"passed": True, "checked": total, "events": 5, "failures": {}, "conditional": {}},
            )
            env = {k: v for k, v in os.environ.items() if k != "LOOM_BIN"}
            env["LOOM_DESKTOP_BIN"] = str(runner)
            with patch("platform.mac_ver", return_value=("", ("", "", ""), "")):
                problems = packer["test_contracts"](environment=env)
            self.assertEqual(problems, [])
            args = args_log.read_text().splitlines()
            self.assertEqual(
                args,
                ["--contract-test", str(packer["contracts_file"]), "--prelude", str(packer["prelude_file"])],
            )

    def test_loomdesktop_contract_failures_and_coverage_gaps_are_reported(self):
        total = len(packer["contract_versions"]())
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            failing, _ = self.make_runner(
                folder,
                {"passed": False, "checked": total, "events": 0, "failures": {"Button": ["missing role"]}, "conditional": {}},
                exit_code=1,
            )
            env = {k: v for k, v in os.environ.items() if k != "LOOM_BIN"}
            env["LOOM_DESKTOP_BIN"] = str(failing)
            with patch("platform.mac_ver", return_value=("", ("", "", ""), "")):
                problems = packer["test_contracts"](environment=env)
            self.assertEqual(len(problems), 1)
            self.assertIn("contract check failed", problems[0])
            self.assertIn("missing role", problems[0])

            gap_runner, _ = self.make_runner(
                folder,
                {"passed": True, "checked": total - 1, "events": 1, "failures": {}, "conditional": {"Button": ["untested branch"]}},
            )
            env["LOOM_DESKTOP_BIN"] = str(gap_runner)
            with patch("platform.mac_ver", return_value=("", ("", "", ""), "")):
                gap_problems = packer["test_contracts"](environment=env)
            self.assertIn("builtin: Button: untested branch", gap_problems)
            self.assertIn("builtin: incomplete sample catalog", gap_problems)

    def test_missing_loomdesktop_fails_cleanly_on_linux(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            env = {k: v for k, v in os.environ.items() if k != "LOOM_BIN"}
            env["LOOM_DESKTOP_BIN"] = str(folder / "missing-LoomDesktop")
            with patch("platform.mac_ver", return_value=("", ("", "", ""), "")):
                missing_problems = packer["test_contracts"](environment=env)
                named_problems = packer["test_contracts"](REPO_ROOT / "skins/tdesktop", environment=env)
            self.assertTrue(any("LoomDesktop runner is unavailable" in p for p in missing_problems), missing_problems)
            self.assertTrue(any("LoomDesktop runner is unavailable" in p for p in named_problems), named_problems)

    def test_named_skin_contract_test_composes_prelude_and_passes_reference_on_linux(self):
        total = len(packer["contract_versions"]())
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            captured = folder / "captured.prelude.loom"
            runner = folder / "LoomDesktop"
            args_log = folder / "args.txt"
            runner.write_text(
                "#!/bin/sh\n"
                f'printf "%s\\n" "$@" > "{args_log}"\n'
                'prev=""\n'
                'for arg in "$@"; do\n'
                '  if [ "$prev" = "--prelude" ]; then cp "$arg" "' + str(captured) + '"; fi\n'
                '  prev="$arg"\n'
                'done\n'
                f"printf '%s\\n' '{json.dumps({'passed': True, 'checked': total, 'events': 5, 'failures': {}, 'conditional': {}})}'\n"
            )
            runner.chmod(0o755)
            env = {k: v for k, v in os.environ.items() if k != "LOOM_BIN"}
            env["LOOM_DESKTOP_BIN"] = str(runner)
            with patch("platform.mac_ver", return_value=("", ("", "", ""), "")):
                problems = packer["test_contracts"](REPO_ROOT / "skins/tdesktop", environment=env)
            self.assertEqual(problems, [])
            args = args_log.read_text().splitlines()
            self.assertEqual(args[0], "--contract-test")
            self.assertEqual(args[1], str(packer["contracts_file"]))
            self.assertEqual(args[2], "--prelude")
            self.assertEqual(args[4:], ["--reference", str(packer["prelude_file"])])
            composed = captured.read_text(encoding="utf-8")
            self.assertIn("//@family ", composed)
            self.assertNotIn("{{barFadeColors}}", composed)

    def test_validate_runs_named_skins_via_loomdesktop_on_linux(self):
        total = len(packer["contract_versions"]())
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            runner, args_log = self.make_runner(
                folder,
                {"passed": True, "checked": total, "events": 2, "failures": {}, "conditional": {}},
            )
            env = {k: v for k, v in os.environ.items() if k != "LOOM_BIN"}
            env["LOOM_DESKTOP_BIN"] = str(runner)
            with patch("platform.mac_ver", return_value=("", ("", "", ""), "")):
                problems = packer["validate"]([REPO_ROOT / "skins/tdesktop"], environment=env)
            self.assertEqual(problems, [])
            args = args_log.read_text().splitlines()
            self.assertIn("--reference", args)

    def test_skin_chain_and_compose_prelude_handle_inheritance_tokens_and_cycles(self):
        composed, chain = packer["compose_prelude"](REPO_ROOT / "skins/tdesktop")
        self.assertEqual(chain, ["desktop-base", "tdesktop"])
        self.assertIn("component AboutVersionInfo(", composed)
        with tempfile.TemporaryDirectory() as temp:
            root_dir = Path(temp)
            parent = root_dir / "parent"
            child = root_dir / "child"
            (parent / "components").mkdir(parents=True)
            (child / "components").mkdir(parents=True)
            (parent / "manifest.json").write_text(json.dumps({"id": "parent"}))
            (parent / "style.json").write_text(json.dumps({"tokens": {"density": 110, "modalHeaderHeight": 64}}))
            (parent / "components/AboutVersionInfo.loom").write_text("component AboutVersionInfo(a) { Text(\"parent\") }\n")
            (child / "manifest.json").write_text(json.dumps({"id": "child", "extends": "parent"}))
            (child / "components/AboutVersionInfo.loom").write_text("component AboutVersionInfo(a) { Text(\"child\") }\n")
            text, ids = packer["compose_prelude"](child)
            self.assertEqual(ids, ["parent", "child"])
            self.assertIn("let modalHeaderHeight = 64\n", text)
            self.assertIn('Text("child")', text)
            self.assertNotIn('Text("parent")', text)

            # Cycle detection.
            (parent / "manifest.json").write_text(json.dumps({"id": "parent", "extends": "child"}))
            with self.assertRaisesRegex(ValueError, "cycle"):
                packer["skin_chain"](child)

    def test_desktop_runner_discovers_windows_executable(self):
        with tempfile.TemporaryDirectory() as temp:
            exe = Path(temp) / "LoomDesktop.exe"
            exe.write_text("stub")
            exe.chmod(0o755)
            with patch("sys.platform", "win32"), patch("shutil.which", side_effect=lambda name: str(exe) if name == "LoomDesktop.exe" else None):
                found = packer["desktop_runner"]({})
            self.assertEqual(found, exe)
