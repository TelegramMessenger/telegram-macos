import importlib.machinery
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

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
