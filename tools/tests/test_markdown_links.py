import importlib.machinery
import importlib.util
from pathlib import Path
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


def load_checker():
    path = ROOT / "tools/check-markdown-links.py"
    loader = importlib.machinery.SourceFileLoader("check_markdown_links", str(path))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


checker = load_checker()


class MarkdownAnchorTests(unittest.TestCase):
    def anchors(self, source: str) -> set[str]:
        with tempfile.NamedTemporaryFile("w", suffix=".md", encoding="utf-8") as file:
            file.write(source)
            file.flush()
            return checker.extract_anchors(Path(file.name))

    def test_only_real_html_attributes_become_anchors(self):
        anchors = self.anchors(
            'Write id="sample" in a code example.\n'
            '<div data-example="id=\\"nested\\"">visible</div>\n'
            '<!-- <span id="commented">ignored</span> -->\n'
            '<section id="real" name="alias"></section>\n'
        )

        self.assertIn("real", anchors)
        self.assertIn("alias", anchors)
        self.assertNotIn("sample", anchors)
        self.assertNotIn("nested", anchors)
        self.assertNotIn("commented", anchors)

    def test_fenced_html_is_not_an_anchor(self):
        anchors = self.anchors("```html\n<div id=\"example\"></div>\n```\n<div id=\"real\"></div>\n")

        self.assertIn("real", anchors)
        self.assertNotIn("example", anchors)


if __name__ == "__main__":
    unittest.main()
