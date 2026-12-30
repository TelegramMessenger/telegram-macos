import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

mod = runpy.run_path(str(Path(__file__).with_name("split-prelude.py")))
items_of = mod["items_of"]
assign = mod["assign"]
render = mod["render"]


class SplitPreludeTests(unittest.TestCase):
    def test_shader_family_stays_out_of_the_core(self):
        source = 'let speed = 1\nfunc rate() = speed\ncomponent Gem() {}\nshader shine """\nbody\n"""'
        items = items_of(source, mod["FAMILIES"] + "/gem.loom")
        modules, _ = assign(items, {})
        self.assertEqual(render(items, modules), {"gem": source + "\n"})

    def test_multiline_declaration_text(self):
        source = 'let s = """\n\ncomponent Fake\n"""'
        items = items_of(source, "a.loom")
        self.assertEqual([item.name for item in items], ["s"])
        self.assertEqual(render(items, {"s": ""}), {"": source + "\n"})

    def test_literal_family_name(self):
        source = 'let s = "Card"\ncomponent Card() {}'
        contracts = {"Card": {"family": "media"}}
        self.assertEqual(assign(items_of(source, "a.loom"), contracts), ({"s": "", "Card": "media"}, []))

        interp = r'let s = "\(Card())"' + "\ncomponent Card() {}"
        self.assertEqual(assign(items_of(interp, "a.loom"), contracts), ({"s": "", "Card": ""}, ["Card"]))

    def test_a_file_that_cannot_be_read_is_named_without_a_traceback(self):
        script = str(Path(__file__).with_name("split-prelude.py"))
        with tempfile.TemporaryDirectory() as folder:
            resources = Path(folder, mod["RESOURCES"])
            families = resources / "families"
            families.mkdir(parents=True)
            prelude = resources / "prelude.loom"
            family = families / "media.loom"
            contracts = resources / "contracts.json"
            good = {prelude: b"component Core() {}\n", family: b"component Card() {}\n",
                    contracts: b'{"contracts": {"Card": {"family": "media"}}}'}
            for path, content, reason in (
                (None, None, None),
                (prelude, None, "No such file or directory"),
                (prelude, b"\xff\xfe", "not UTF-8 text"),
                (family, b"\xff\xfe", "not UTF-8 text"),
                (contracts, None, "No such file or directory"),
                (contracts, b"\xff\xfe", "not UTF-8 text"),
                (contracts, b"", "not JSON: Expecting value: line 1 column 1 (char 0)"),
                (contracts, b"[]", "expected a contracts object"),
            ):
                for file, text in good.items():
                    file.write_bytes(text)
                if path and content is None:
                    path.unlink()
                elif path:
                    path.write_bytes(content)
                before = {file: file.read_bytes() for file in good if file.exists()}
                for mode in ((), ("--check",)):
                    with self.subTest(path=path, content=content, mode=mode):
                        result = subprocess.run([sys.executable, "-B", script, "--root", folder, *mode],
                                                capture_output=True, text=True, encoding="utf-8")
                        if path is None:
                            self.assertEqual((result.returncode, result.stderr), (0, ""))
                            continue
                        name = path.relative_to(folder).as_posix()
                        self.assertEqual(result.stderr, "%s: %s\n" % (name, reason))
                        self.assertEqual((result.returncode, result.stdout), (1, ""))
                        self.assertEqual({file: file.read_bytes() for file in good if file.exists()}, before)


if __name__ == "__main__":
    unittest.main()
