import runpy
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


if __name__ == "__main__":
    unittest.main()
