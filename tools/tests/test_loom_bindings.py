import importlib.machinery
import importlib.util
import sys
import unittest
from pathlib import Path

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


if __name__ == "__main__":
    unittest.main()
