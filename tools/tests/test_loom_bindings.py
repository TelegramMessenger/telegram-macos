import importlib.machinery
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(TOOLS))


def load(name, file):
    loader = importlib.machinery.SourceFileLoader(name, str(TOOLS / file))
    spec = importlib.util.spec_from_loader(name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


bindings = load("loom_bindings", "loom-bindings")
codemod = load("loom_bindings_codemod", "loom-bindings-codemod")


class LoomBindingsTests(unittest.TestCase):
    def test_types(self):
        self.assertEqual(bindings.swift_type("string", False), "String")
        self.assertEqual(bindings.swift_type("string", True), "String?")
        self.assertEqual(bindings.swift_type("[int]", False), "[Int]")
        self.assertEqual(bindings.swift_type("peerId?", False), "PeerId?")
        self.assertEqual(bindings.swift_type(None, True), "Value")
        self.assertEqual(bindings.swift_type("unknown", False), "Value")

    def test_render(self):
        library = {"name": "demo", "functions": [
            {"name": "set", "parameters": ["key", "on"], "parameterTypes": ["string", "bool"], "kind": "action"},
            {"name": "state", "kind": "source"},
            {"name": "confirm", "parameters": ["text"], "kind": "action"},
            {"name": "confirm", "parameters": ["text"], "kind": "async"},
            {"name": "size", "parameters": ["width"], "parameterTypes": ["number"], "optional": 1, "kind": "pure"},
        ]}
        text = bindings.render([library])
        self.assertIn('func set(_ body: @escaping (_ key: String, _ on: Bool, _ call: LoomCall) -> Void) { libraries.bindAction("demo.set", body) }', text)
        self.assertIn('func state(_ body: @escaping (_ emit: LoomEmit) -> () -> Void) { libraries.bindSource("demo.state", body) }', text)
        self.assertIn('func confirmAsync(_ body: @escaping (_ text: Value, _ call: LoomCall) -> Void)', text)
        self.assertIn('func size<R: LoomValueConvertible>(_ body: @escaping (_ width: Double?) -> R)', text)
        self.assertIn("var demo: DemoLibrary", text)

    def test_async_only_target_keeps_the_catalog_method_name(self):
        library = {"name": "ui", "functions": [
            {"name": "confirm", "kind": "action", "parameterTypes": ["peerId"]},
            {"name": "confirm", "kind": "async"},
        ]}
        text = bindings.render([library], {"ui": {"confirmAsync"}})
        self.assertIn("func confirmAsync(", text)
        self.assertIn('libraries.bindAsync("ui.confirm", body)', text)
        self.assertNotIn("func confirm(", text)
        self.assertNotIn("import Postbox", text)

    def test_plan_finds_bindings_in_swift_code(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            package = root / "packages/Demo"
            sources = package / "Sources/Demo"
            sources.mkdir(parents=True)
            (package / "Package.swift").write_text(
                'let package = Package(name: "Demo", targets: ['
                '.target(name: "Demo", resources: [.copy("Screen.loom")])])'
            )
            catalog = root / "TelegramLibraries.json"
            catalog.write_text('[{"name":"app","functions":[{"name":"open","kind":"action"}]}]')
            source = sources / "Demo.swift"
            generated = sources / "LoomBindings+Demo.generated.swift"
            with patch.object(bindings, "CATALOG", catalog):
                source.write_text("libraries.bind.app.open(handler)")
                expected, stale = bindings.plan(root)
                self.assertIn("func open(", expected[generated])
                self.assertEqual(stale, [])
                generated.write_text(expected[generated])
                for code in (
                    "libraries.bind\n    .app.open(handler)",
                    "libraries.bind.app\n    .open(handler)",
                    "libraries.bind /* outer /* inner */ */ .app.`open`(handler)",
                    r'print("method = \(libraries.bind.app.open)")',
                ):
                    with self.subTest(code=code):
                        source.write_text(code)
                        self.assertEqual(bindings.plan(root), (expected, []))
                for code in (
                    "// libraries.bind.app.open(handler)",
                    'let example = "bind.app.open"',
                    r'print("\(libraries.bind)".app.open)',
                ):
                    with self.subTest(code=code):
                        source.write_text(code)
                        self.assertEqual(bindings.plan(root), ({}, [generated]))
                source.write_text("")
                (sources / "Screen.loom").write_text('Text("bind.app.open")')
                self.assertEqual(bindings.plan(root), ({}, [generated]))

    def test_sparse_checkout_keeps_bindings_of_omitted_sources(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            tools = root / "tools"
            tools.mkdir()
            for name in ("loom-bindings", "l10n_source.py"):
                shutil.copyfile(TOOLS / name, tools / name)
            package = root / "packages/Demo"
            sources = package / "Sources/Demo"
            (sources / "Visible").mkdir(parents=True)
            (sources / "Hidden").mkdir()
            (package / "Package.swift").write_text(
                'let package = Package(name: "Demo", targets: [.target(name: "Demo")])',
                encoding="utf-8")
            catalog = root / bindings.CATALOG.relative_to(bindings.ROOT)
            catalog.parent.mkdir(parents=True)
            catalog.write_text(json.dumps([{"name": "demo", "functions": [
                {"name": "open", "kind": "action"}, {"name": "close", "kind": "action"}
            ]}]), encoding="utf-8")
            (sources / "Visible/Use.swift").write_text("libraries.bind.demo.open(handler)\n", encoding="utf-8")
            hidden = sources / "Hidden/Use.swift"
            hidden.write_text("libraries.bind.demo.close(handler)\n", encoding="utf-8")
            generated = sources / "LoomBindings+Demo.generated.swift"

            def git(*args):
                return subprocess.run(["git", "-C", str(root), "-c", "user.name=Test", "-c",
                                       "user.email=test@example.com", *args], check=True,
                                      capture_output=True, text=True)

            def run(*args):
                return subprocess.run([sys.executable, "-B", str(tools / "loom-bindings"), *args],
                                      capture_output=True, text=True, encoding="utf-8")

            git("init", "-q")
            initial = run("gen")
            self.assertEqual(initial.returncode, 0, initial.stdout + initial.stderr)
            before = generated.read_bytes()
            self.assertIn(b"func open(", before)
            self.assertIn(b"func close(", before)
            self.assertEqual(run("--check").returncode, 0)
            git("add", ".")
            git("commit", "-qm", "binding fixture")
            git("sparse-checkout", "init", "--cone")
            git("sparse-checkout", "set", "packages/Demo/Sources/Demo/Visible",
                str(catalog.parent.relative_to(root).as_posix()), "tools")
            self.assertFalse(hidden.exists())
            self.assertIn("S packages/Demo/Sources/Demo/Hidden/Use.swift", git("ls-files", "-t").stdout)

            for args in (("--check",), ("gen",)):
                with self.subTest(args=args):
                    result = run(*args)
                    self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertIn("sparse checkout omits 1 binding inputs", result.stderr)
                    self.assertIn("packages/Demo/Sources/Demo/Hidden/Use.swift", result.stderr)
                    self.assertEqual(generated.read_bytes(), before)
            git("sparse-checkout", "disable")
            self.assertTrue(hidden.exists())
            self.assertEqual(run("--check").returncode, 0)
            self.assertEqual(generated.read_bytes(), before)
            hidden.unlink()
            result = run("gen")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotIn(b"func close(", generated.read_bytes())
            self.assertIn(b"func open(", generated.read_bytes())
            self.assertEqual(run("--check").returncode, 0)

    def test_codemod(self):
        catalog = {
            ("demo.set", "action"): ("demo", {"name": "set", "parameters": ["key", "on"], "kind": "action"}),
            ("demo.open", "action"): ("demo", {"name": "open", "parameters": ["id"], "kind": "action"}),
            ("demo.state", "source"): ("demo", {"name": "state", "kind": "source"}),
        }
        source = (
            'libraries.implementAction("demo.set") { args, _ in\n'
            '    guard args.count == 2 else { return }\n'
            '    store.set(args[0].text, args[1].isTruthy)\n'
            '}\n'
            'libraries.implementAction("demo.open") { args, call in\n'
            '    guard let id = Int64(args[0].text) else { return }\n'
            '    open(PeerId(id), call)\n'
            '}\n'
            'libraries.implementSource("demo.state") { _, _, update in\n'
            '    store.subscribe(update)\n'
            '}\n'
        )
        types = {}
        text, count = codemod.convert(source, catalog, types)
        self.assertEqual(count, 3)
        self.assertIn("libraries.bind.demo.set { key, on, _ in store.set(key, on) }", text)
        self.assertIn("libraries.bind.demo.open { id, call in open(id, call) }", text)
        self.assertIn("libraries.bind.demo.state { emit in store.subscribe(emit.update) }", text)
        self.assertEqual(types[("demo.set", "action")], ["string", "bool"])
        self.assertEqual(types[("demo.open", "action")], ["peerId"])

    def test_codemod_ignores_braces_in_swift_block_comments(self):
        catalog = {("demo.open", "action"): ("demo", {"parameters": ["id"]})}
        for comment in ("/* } */", "/* { */", "/* outer /* nested */ } */"):
            with self.subTest(comment=comment):
                source = (
                    'lib.implementAction("demo.open") { args, _ in\n'
                    f'    {comment}\n'
                    '    open(args[0].text)\n'
                    '}\n'
                )
                types = {}
                text, count = codemod.convert(source, catalog, types)
                self.assertEqual(count, 1)
                self.assertEqual(text, 'lib.bind.demo.open { id, _ in\n    ' + comment + '\n    open(id)\n}\n')
                self.assertEqual(types[("demo.open", "action")], ["string"])

    def test_codemod_leaves_unclosed_block_comment_alone(self):
        catalog = {("demo.open", "action"): ("demo", {"parameters": ["id"]})}
        source = 'lib.implementAction("demo.open") { args, _ in /* unfinished }'
        types = {}
        self.assertEqual(codemod.convert(source, catalog, types), (source, 0))
        self.assertEqual(types, {})

    def test_codemod_skips_examples_before_a_live_binding(self):
        catalog = {("demo.open", "action"): ("demo", {"parameters": ["id"]})}
        example = 'lib.implementAction("demo.open") { args, _ in open(args[0].text) }'
        for prefix in (f"// {example}\n", f"/* outer /* {example} */ */\n", f'let sample = """\n{example}\n"""\n'):
            with self.subTest(prefix=prefix):
                types = {}
                self.assertEqual(codemod.convert(prefix, catalog, types), (prefix, 0))
                self.assertEqual(types, {})
                text, count = codemod.convert(prefix + example, catalog, types)
                self.assertEqual(count, 1)
                self.assertEqual(text, prefix + "lib.bind.demo.open { id, _ in open(id) }")
                self.assertEqual(types[("demo.open", "action")], ["string"])

    def test_codemod_preserves_literal_arguments_and_converts_interpolations(self):
        catalog = {("store.remove", "action"): ("store", {"parameters": ["key"], "parameterTypes": ["string"]})}
        body = (
            '    /* args[0].text /* nested */ */\n'
            r'    record("args[0].text, \"quoted\", \\(args[0].text)", args[0].text)' '\n'
            r'    record(#"args[0].text " } " \#(args[0].text)"#, args[0].text)' '\n'
            '    record("""\nargs[0].text\n""", args[0].text) // args[0].text\n'
        )
        source = 'lib.implementAction("store.remove") { args, _ in\n' + body + '}\n'
        expected = body.replace(', args[0].text)', ', key)').replace(r'\#(args[0].text)', r'\#(key)')
        types = {}
        self.assertEqual(codemod.convert(source, catalog, types), ('lib.bind.store.remove { key, _ in\n' + expected + '}\n', 1))
        self.assertEqual(types[("store.remove", "action")], ["string"])

    def test_codemod_preserves_literal_callback_names(self):
        catalog = {("demo.state", "source"): ("demo", {"kind": "source"})}
        source = r'lib.implementSource("demo.state") { _, call, update in update(.string("call update: \(call.id)")); return {} }'
        expected = r'lib.bind.demo.state { emit in emit(.string("call update: \(emit.call.id)")); return {} }'
        self.assertEqual(codemod.convert(source, catalog, {}), (expected, 1))

    def test_codemod_only_rewrites_standalone_argument_references(self):
        catalog = {("store.remove", "action"): ("store", {"parameters": ["key"], "parameterTypes": ["string"]})}
        body = 'record(backup_args[0].text, object.args[0].text, backup_args.first?.text ?? "", parseInt64(args[0].text))'
        source = 'lib.implementAction("store.remove") { args, _ in ' + body + ' }'
        expected = 'lib.bind.store.remove { key, _ in ' + body.replace("parseInt64(args[0].text)", "parseInt64(key)") + ' }'
        self.assertEqual(codemod.convert(source, catalog, {}), (expected, 1))
        unsupported = source.replace("parseInt64(args[0].text)", "args[0].textual")
        self.assertEqual(codemod.convert(unsupported, catalog, {}), (unsupported, 0))

    def test_codemod_leaves_ambiguous_slashes_for_manual_migration(self):
        catalog = {("store.remove", "action"): ("store", {"parameters": ["key"], "parameterTypes": ["string"]})}
        prefix = 'lib.implementAction("store.remove") { args, _ in '
        uncertain = prefix + 'let re = /args[0].text/; print("args", re, args[0].text) }\n'
        arithmetic = prefix + 'record(12 / 6, args[0].text) }\n'
        self.assertEqual(codemod.convert(uncertain + arithmetic, catalog, {}),
                         (uncertain + 'lib.bind.store.remove { key, _ in record(12 / 6, key) }\n', 1))

    def test_follow(self):
        source = (
            'libraries.bind.demo.state { emit in\n'
            '            let disposable = (signal |> deliverOnMainQueue).start(next: { value in\n'
            '                emit(.int(value))\n'
            '            })\n'
            '            return { disposable.dispose() }\n'
            '}\n'
        )
        self.assertIn("return emit.observe(signal) { value in .int(value) }", codemod.follow(source))
        example = 'let documentation = """\n' + source + '"""\n'
        self.assertEqual(codemod.follow(example), example)
        literal = '"""\n               first line\n               second line\n               """'
        multiline = source.replace(".int(value)", ".string(" + literal + ")")
        converted = codemod.follow(multiline)
        self.assertIn("return emit.follow(signal) { value in", converted)
        self.assertIn("emit(.string(" + literal + "))", converted)

    def _write_lf(self, path, text):
        with open(path, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(text)

    def _non_utf8_env(self):
        env = dict(os.environ)
        env["PYTHONCOERCECLOCALE"] = "0"
        env["LC_ALL"] = "C"
        env["LANG"] = "C"
        env.pop("PYTHONUTF8", None)
        return env

    def test_cli_check_and_app_data_handle_utf8_without_utf8_mode(self):
        env = self._non_utf8_env()
        check = subprocess.run(
            [sys.executable, "-X", "utf8=0", "-B", str(TOOLS / "loom-bindings"), "--check"],
            env=env,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        self.assertEqual(check.returncode, 0, check.stdout + check.stderr)
        self.assertIn("Loom bindings are current", check.stdout)

        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / "LoomAppData.generated.swift"
            app_data = subprocess.run(
                [sys.executable, "-X", "utf8=0", "-B", str(TOOLS / "loom-bindings"), "--app-data", str(bindings.CATALOG), str(output)],
                env=env,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            self.assertEqual(app_data.returncode, 0, app_data.stdout + app_data.stderr)
            raw = output.read_bytes()
            self.assertNotIn(b"\r\n", raw)
            self.assertIn("public enum LoomAppDataRead", raw.decode("utf-8"))

    def test_app_data_uses_swift_string_literals(self):
        function = {
            "name": "open", "appData": "openSection", "kind": "action", "handler": "section",
            "parameters": ["focus"], "parameterTypes": ["string"], "optional": 1,
            "defaults": ['Café 🦋 "test" \\(name)\n\b\f\x1f\x7f'],
            "rules": {"focus": ["首页", "Назад"]},
        }
        with tempfile.TemporaryDirectory() as tmp:
            catalog = Path(tmp) / "TelegramLibraries.json"
            output = Path(tmp) / "AppData.swift"
            catalog.write_text(json.dumps([{"name": "demo", "functions": [function]}]), encoding="utf-8")
            subprocess.run(
                [sys.executable, "-B", str(TOOLS / "loom-bindings"), "--app-data", str(catalog), str(output)],
                check=True,
            )
            text = output.read_text(encoding="utf-8")
            self.assertIn(r'.string("Café 🦋 \"test\" \\(name)\n\u{8}\u{c}\u{1f}\u{7f}")', text)
            self.assertIn('.choices(["首页", "Назад"])', text)

    def test_gen_and_check_emit_posix_paths_and_lf_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            pkg = root / "packages/Demo"
            src = pkg / "Sources/Demo"
            src.mkdir(parents=True)
            self._write_lf(
                pkg / "Package.swift",
                'import PackageDescription\nlet package = Package(name: "Demo", targets: [.target(name: "Demo")])\n',
            )
            swift = src / "Demo.swift"
            self._write_lf(swift, 'libraries.bind.demo.open { id, call in _ = (id, call) }\n')
            catalog = root / "TelegramLibraries.json"
            self._write_lf(
                catalog,
                json.dumps([{"name": "demo", "doc": "UTF-8 — 🚀", "functions": [{"name": "open", "parameters": ["id"], "parameterTypes": ["string"], "kind": "action"}]}], ensure_ascii=False),
            )
            expected_rel = "packages/Demo/Sources/Demo/LoomBindings+Demo.generated.swift"
            generated = root / expected_rel

            def run_cli(*argv):
                buf = io.StringIO()
                with mock.patch.object(bindings, "ROOT", root), mock.patch.object(bindings, "CATALOG", catalog), mock.patch.object(sys, "argv", ["loom-bindings", *argv]), redirect_stdout(buf):
                    code = bindings.main()
                return code, buf.getvalue()

            code, out = run_cli("--check")
            self.assertEqual(code, 1)
            self.assertIn(expected_rel, out)
            self.assertNotIn("\\", out)

            code, out = run_cli("gen")
            self.assertEqual(code, 0, out)
            self.assertIn(f"wrote {expected_rel}", out)
            self.assertTrue(generated.exists())
            self.assertNotIn(b"\r\n", generated.read_bytes())

            code, out = run_cli("--check")
            self.assertEqual(code, 0, out)

            self._write_lf(swift, "let unused = 1\n")
            code, out = run_cli("--check")
            self.assertEqual(code, 1)
            self.assertIn(f"{expected_rel} (no longer used)", out)
            self.assertNotIn("\\", out)

            code, out = run_cli("gen")
            self.assertEqual(code, 0, out)
            self.assertIn(f"removed {expected_rel}", out)
            self.assertFalse(generated.exists())

    def test_codemod_handles_utf8_catalog_and_writes_lf(self):
        env = self._non_utf8_env()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            swift = root / "Sample.swift"
            self._write_lf(
                swift,
                'let greeting = "Привет — 🚀"\n'
                'libraries.implementAction("ui.toast") { args, _ in\n'
                '    show(args[0].text)\n'
                '}\n',
            )
            dry = subprocess.run(
                [sys.executable, "-X", "utf8=0", "-B", str(TOOLS / "loom-bindings-codemod"), "--dry-run", str(swift)],
                env=env,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            self.assertEqual(dry.returncode, 0, dry.stdout + dry.stderr)

            catalog = root / "TelegramLibraries.json"
            self._write_lf(
                catalog,
                '[\n'
                '  {\n'
                '    "name": "demo",\n'
                '    "doc": "UTF-8 — 🚀",\n'
                '    "functions": [\n'
                '      {"name":"open","parameters":["id"],"kind":"action"}\n'
                '    ]\n'
                '  }\n'
                ']\n',
            )
            with mock.patch.object(codemod, "CATALOG", catalog):
                codemod.write_types({("demo.open", "action"): ["string"]})
            raw = catalog.read_bytes()
            self.assertNotIn(b"\r\n", raw)
            decoded = raw.decode("utf-8")
            self.assertIn("UTF-8 — 🚀", decoded)
            self.assertIn('"parameterTypes":["string"]', decoded)


if __name__ == "__main__":
    unittest.main()
