import importlib.machinery
import importlib.util
import json
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import mock_open, patch

TOOL = Path(__file__).resolve().parents[1] / "loom-bindings-codemod"
sys.path.insert(0, str(TOOL.parent))
loader = importlib.machinery.SourceFileLoader("loom_bindings_codemod", str(TOOL))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)


class LoomBindingsCodemodTests(unittest.TestCase):
    def _write(self, entry):
        raw = '[{\n"name":"x",\n"functions":[\n' + entry + '\n]}]'
        handle = mock_open()
        with patch.dict(
            mod.write_types.__globals__,
            CATALOG=SimpleNamespace(read_text=lambda **kw: raw),
            open=handle,
        ):
            mod.write_types({("x.f", "pure"): ["string"]})
        return json.loads(handle().write.call_args.args[0])[0]["functions"]

    def test_normalize_preserves_count_condition_in_if(self):
        self.assertEqual(
            mod.normalize("if args.count >= 1, ready { run() }"),
            "if args.count >= 1, ready { run() }",
        )

    def test_write_types_edits_only_the_matching_library_and_kind(self):
        raw = (
            '[{"name":"other","functions":[{"name":"f","parameters":["a"]}]},'
            '{"summary":{"name":"x","functions":[]},"functions":['
            '{"name":"f","kind":"action","parameters":["a"]},'
            '{"name":"x.f","doc":{"parameters":[]},"parameters" : ["a]"]},'
            '{"name":"g","parameters":["b"],"parameterTypes":["bool"]}'
            '],"name":"x"}]'
        )
        handle = mock_open()
        with patch.dict(
            mod.write_types.__globals__,
            CATALOG=SimpleNamespace(read_text=lambda **kw: raw),
            open=handle,
        ):
            mod.write_types({("x.f", "pure"): ["string"], ("x.g", "pure"): ["int"]})
        expected = raw.replace('["a]"]', '["a]"],"parameterTypes":["string"]')
        handle().write.assert_called_once_with(expected)

    def test_write_types_defaults_missing_kind_to_pure(self):
        self.assertEqual(
            self._write('{"name":"f","parameters":["a"]}'),
            [{"name": "f", "parameters": ["a"], "parameterTypes": ["string"]}],
        )

    def test_write_types_handles_multiline_function_object(self):
        self.assertEqual(
            self._write('{"name":"f","kind":"pure",\n"parameters":["a"]}'),
            [{"name": "f", "kind": "pure", "parameters": ["a"], "parameterTypes": ["string"]}],
        )


if __name__ == "__main__":
    unittest.main()
