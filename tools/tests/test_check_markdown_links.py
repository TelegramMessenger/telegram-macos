import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


CHECKER = Path(__file__).resolve().parents[1] / "check-markdown-links.py"


class MarkdownLinkTests(unittest.TestCase):
    def test_data_attributes_do_not_hide_missing_anchors(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            page.write_text('<a data-id="row" data-name="label" id="real"></a>\n'
                            "<a\tNAME='legacy'></a>\n\n"
                            "[row](#row) [label](#label) [real](#real) [legacy](#legacy)\n",
                            encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("missing anchor #row", result.stdout)
            self.assertIn("missing anchor #label", result.stdout)
            self.assertEqual(result.stdout.count("missing anchor"), 2, result.stdout)

    def test_inline_backticks_at_line_start_do_not_hide_following_links_or_headings(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory).resolve() / "index.md"
            page.write_text("[jump](#setup)\n\n```[example](ignored.md)```\n\n"
                            "# Setup\n[broken](#missing)\n"
                            "~~~lang`tag\n[ignored](#inside)\n~~~\n", encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("2 relative links: 1 broken", result.stdout)
            self.assertIn("missing anchor #missing", result.stdout)

    def test_linked_images_and_their_outer_links_are_both_checked(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            (page.parent / "badge(v2).png").touch()
            page.write_text("[![Download](missing.png)](https://example.org)\n"
                            "[![Badge](badge(v2).png)](missing.md)\n"
                            "[![Badge](<badge(v2).png>)](#ok)\n"
                            "# OK\n", encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("5 relative links: 2 broken", result.stdout)
            self.assertIn(":1: missing.png (missing target)", result.stdout)
            self.assertIn(":2: missing.md (missing target)", result.stdout)

    def test_heading_uses_link_label_without_nested_destination(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            (page.parent / "guide(v2).md").touch()
            page.write_text("# Read [the guide](guide(v2).md) today\n"
                            "## [the guide](<guide(v2).md>)\n"
                            "[First](#read-the-guide-today) [Second](#the-guide) [Bad](#the-guidemd)\n",
                            encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("missing anchor #the-guidemd", result.stdout)
            self.assertEqual(result.stdout.count("missing anchor"), 1, result.stdout)

    def test_inline_html_examples_do_not_create_anchors(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            page.write_text('Example: `<a id="sample"></a>` and <a name="real"></a>\n\n'
                            '[Example](#sample) [Jump](#real)\n', encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("missing anchor #sample", result.stdout)
            self.assertNotIn("missing anchor #real", result.stdout)

    def test_escaped_punctuation_in_paths_and_fragments(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Guide[v2].md").write_text("# First steps\n", encoding="utf-8")
            page = root / "index.md"
            page.write_text(r"[inline](Guide\[v2\].md#first\-steps)" "\n"
                            r"[ref]: <Guide\[v2\].md#first\-steps>" "\n"
                            r"[broken](Guide\[v2\].md#not\-here)" "\n"
                            r"[missing](Missing\[v2\].md)" "\n", encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("4 relative links: 2 broken", result.stdout)
            self.assertIn("missing anchor #not-here", result.stdout)
            self.assertIn(r"Missing\[v2\].md (missing target)", result.stdout)

    def test_escaped_parentheses_in_link_destinations(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Guide(v2).md").write_text("# Setup\n", encoding="utf-8")
            page = root / "index.md"
            page.write_text(r"[inline](Guide\(v2\).md#setup)" "\n"
                            r"[ref]: Guide\(v2\).md#setup" "\n"
                            r"[broken](Guide\(v2\).md#gone)" "\n", encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("3 relative links: 1 broken", result.stdout)
            self.assertIn("missing anchor #gone", result.stdout)

    def test_numbered_headings_share_anchor_names_with_duplicates(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            page.write_text("# Foo\n# Foo-1\n# Foo\n# Bar\n# Bar\n# Bar-1\n\n"
                            "[third Foo](#foo-2)\n[third Bar](#bar-1-1)\n[missing](#foo-3)\n",
                            encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("missing anchor #foo-3", result.stdout)
            self.assertEqual(result.stdout.count("missing anchor"), 1, result.stdout)

    def test_network_paths_are_not_repository_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            page.write_text("[external](//example.org/page#section)\n"
                            "[asset]: //cdn.example.org/image.png\n"
                            "[local](/missing-local-page.md)\n", encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("missing-local-page.md", result.stdout)
            self.assertNotIn("example.org", result.stdout)
            self.assertEqual(result.stdout.count("missing target"), 1, result.stdout)

    def test_indented_code_is_not_scanned_for_links_or_anchors(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            page.write_text(
                "Intro\n\n"
                "    [hidden](missing.md)\n"
                "\t<a id=\"hidden\"></a>\n"
                "    # Hidden\n\n"
                "- item\n"
                "    [continued](also-missing.md)\n"
                "Paragraph\n"
                "    [wrapped](wrapped-missing.md)\n"
                "   [three](three-missing.md)\n"
                "[anchor](#hidden)\n"
                "[real](real-missing.md)\n",
                encoding="utf-8",
            )
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertNotIn(": missing.md (missing target)", result.stdout)
            self.assertIn("also-missing.md (missing target)", result.stdout)
            self.assertIn("wrapped-missing.md (missing target)", result.stdout)
            self.assertIn("three-missing.md (missing target)", result.stdout)
            self.assertIn("real-missing.md (missing target)", result.stdout)
            self.assertIn("missing anchor #hidden", result.stdout)
            self.assertIn("5 relative links: 5 broken", result.stdout)

    def test_reference_destinations_with_spaces(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "User Guide.md").write_text("# Setup\n", encoding="utf-8")
            page = root / "index.md"
            for target, error in [
                ("<User Guide.md#setup>", None),
                ("User%20Guide.md#setup", None),
                ("<User Guide.md#gone>", "missing anchor #gone"),
                ("<Missing Guide.md>", "missing target"),
            ]:
                with self.subTest(target=target):
                    page.write_text(f'[Guide][ref]\n\n[ref]: {target} "Manual"\n', encoding="utf-8")
                    result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, 1 if error else 0, result.stdout + result.stderr)
                    self.assertIn("1 relative links", result.stdout)
                    if error:
                        self.assertIn(f"{target[1:-1]} ({error})", result.stdout)

    def test_invalid_path_does_not_stop_link_checks(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            page.write_text("[Invalid](a%00b.md)\n[Missing](next.md)\n[Valid](index.md?x=%00)\n",
                            encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertNotIn("Traceback", result.stderr)
            self.assertIn("index.md:1: a%00b.md (invalid path: NUL byte)", result.stdout)
            self.assertIn("index.md:2: next.md (missing target)", result.stdout)
            self.assertIn("3 relative links: 2 broken", result.stdout)

    def test_backslash_pairs_before_link_labels(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            lines = ["\\" * count + f"[Link]({count}.md)" for count in range(5)]
            page.write_text("\n".join(lines), encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("3 relative links: 3 broken", result.stdout)
            for count in (0, 2, 4):
                self.assertIn(f"index.md:{count + 1}: {count}.md (missing target)", result.stdout)


if __name__ == "__main__":
    unittest.main()
