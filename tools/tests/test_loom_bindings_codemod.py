import errno
import importlib.machinery
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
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


class LoomBindingsCodemodFileTests(unittest.TestCase):
    catalog = '[{"name":"x","functions":[{"name":"f","parameters":["a"]}]}]\n'
    source = 'func install(libraries: Libraries) {\n    libraries.implement("x.f") { args in\n        return .string(args[0].text)\n    }\n}\n'
    converted = 'func install(libraries: Libraries) {\n    libraries.bind.x.f { a -> Value in return .string(a) }\n}\n'

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "tools").mkdir()
        for name in ("loom-bindings-codemod", "l10n_source.py"):
            shutil.copy2(TOOL.parent / name, self.root / "tools" / name)
        self.catalog_path = self.root / mod.CATALOG.relative_to(mod.ROOT)
        self.catalog_path.parent.mkdir(parents=True)
        self.catalog_path.write_text(self.catalog, encoding="utf-8")
        (self.root / "Good.swift").write_text(self.source, encoding="utf-8")

    def run_tool(self, *arguments):
        return subprocess.run([sys.executable, "-B", str(self.root / "tools/loom-bindings-codemod"), *arguments],
                              cwd=self.root, capture_output=True, text=True, encoding="utf-8")

    def test_readable_files_are_converted_and_typed(self):
        result = self.run_tool("Good.swift")
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "  1 Good.swift\n1 implementations\n", ""))
        self.assertEqual((self.root / "Good.swift").read_text(encoding="utf-8"), self.converted)
        self.assertEqual(json.loads(self.catalog_path.read_text(encoding="utf-8"))[0]["functions"][0]["parameterTypes"], ["string"])

    def test_an_unreadable_file_is_named_before_anything_is_written(self):
        (self.root / "Binary.swift").write_bytes(b"\xff\xfe\xff")
        (self.root / "Folder.swift").mkdir()
        for name, reason in (
            ("Missing.swift", os.strerror(errno.ENOENT)),
            ("Folder.swift", ""),
            ("Binary.swift", "not UTF-8"),
        ):
            for arguments in (("Good.swift", name), (name, "Good.swift"), ("--dry-run", "Good.swift", name)):
                with self.subTest(arguments=arguments):
                    result = self.run_tool(*arguments)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, "")
                    self.assertEqual(result.stderr.count("\n"), 2)
                    self.assertIn(f"loom-bindings-codemod: error: {name}: {reason}", result.stderr.splitlines()[-1])
                    self.assertEqual((self.root / "Good.swift").read_text(encoding="utf-8"), self.source)
                    self.assertEqual(self.catalog_path.read_text(encoding="utf-8"), self.catalog)

    def test_non_string_kind_is_rejected_before_anything_is_written(self):
        name = mod.CATALOG.relative_to(mod.ROOT).as_posix()
        error = f"loom-bindings-codemod: error: {name}: x.g: function kind must be a string"
        source = (self.root / "Good.swift").read_bytes()
        for kind in ([], {}, 7, False, None):
            catalog = json.loads(self.catalog)
            catalog[0]["functions"].append({"name": "g", "parameters": ["b"], "kind": kind})
            inputs = {
                self.root / "Good.swift": source,
                self.root / "Other.swift": source.replace(b"x.f", b"x.g"),
                self.catalog_path: json.dumps(catalog).encode("utf-8"),
            }
            for arguments in (("Good.swift", "Other.swift"), ("--dry-run", "Good.swift", "Other.swift")):
                with self.subTest(kind=kind, arguments=arguments):
                    for path, data in inputs.items():
                        path.write_bytes(data)
                    result = self.run_tool(*arguments)
                    self.assertEqual((result.returncode, result.stdout), (2, ""))
                    self.assertEqual(result.stderr.count("\n"), 2)
                    self.assertEqual(result.stderr.splitlines()[-1], error)
                    for path, data in inputs.items():
                        self.assertEqual(path.read_bytes(), data, path)

    def test_a_broken_catalog_is_named_before_anything_is_written(self):
        name = mod.CATALOG.relative_to(mod.ROOT).as_posix()
        for content, reason in (
            (None, os.strerror(errno.ENOENT)),
            (b"\xff\xfe\xff", "not UTF-8"),
            (b"[", "Expecting value"),
            (b"{}", "not a list of libraries"),
            (b"[5]", "not a list of libraries"),
            (b'[{"name":"x"}]', "not a list of libraries"),
            (b'[{"name":"x","functions":[{}]}]', "not a list of libraries"),
        ):
            for arguments in (("Good.swift",), ("--dry-run", "Good.swift")):
                with self.subTest(content=content, arguments=arguments):
                    if content is None:
                        self.catalog_path.unlink(missing_ok=True)
                    else:
                        self.catalog_path.write_bytes(content)
                    result = self.run_tool(*arguments)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, "")
                    self.assertEqual(result.stderr.count("\n"), 2)
                    self.assertIn(f"loom-bindings-codemod: error: {name}: {reason}", result.stderr.splitlines()[-1])
                    self.assertEqual((self.root / "Good.swift").read_text(encoding="utf-8"), self.source)
                    self.assertEqual(self.catalog_path.read_bytes() if content is not None else None, content)


if __name__ == "__main__":
    unittest.main()
