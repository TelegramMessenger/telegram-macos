import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


CHECKER = Path(__file__).resolve().parents[1] / "check-markdown-links.py"


def load_checker():
    spec = importlib.util.spec_from_file_location("check_markdown_links", CHECKER)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load {CHECKER}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class MarkdownLinkTests(unittest.TestCase):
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

    def test_inline_destinations_distinguish_nested_links_and_images(self) -> None:
        checker = load_checker()
        cases = [
            ("[![badge](badge.png)](outer.md)", ["badge.png", "outer.md"]),
            (r"[\![label](inner.md)](outer.md)", ["inner.md"]),
            (r"[\\![badge](badge.png)](outer.md)", ["badge.png", "outer.md"]),
            (r"[\``![badge](ignored.png)`](outer.md)", ["outer.md"]),
            ("[outer [inner](inner.md)](ignored.md) [after](after.md)", ["inner.md", "after.md"]),
            ("[![badge [inner](inner.md)](badge.png)](ignored.md)", ["inner.md", "badge.png"]),
            (
                "[![badge ![logo](logo.png)](badge.png)](outer.md)",
                ["logo.png", "badge.png", "outer.md"],
            ),
        ]
        for line, expected in cases:
            with self.subTest(line=line):
                self.assertEqual(checker.extract_inline_links(line), expected)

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

    def test_only_html_attributes_create_html_anchors(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / "index.md"
            page.write_text(
                'Write id="prose" to identify the example.\n'
                "<a title='example id=\"nested\"' id=\"real\"></a>\n"
                '<!-- <a id="comment"></a> -->\n\n'
                '[Prose](#prose) [Nested](#nested) [Comment](#comment) [Real](#real)\n',
                encoding="utf-8",
            )
            result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            for anchor in ("prose", "nested", "comment"):
                self.assertIn(f"missing anchor #{anchor}", result.stdout)
            self.assertIn("4 relative links: 3 broken", result.stdout)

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


class MarkdownCodeSpanTests(unittest.TestCase):
    def test_code_spans_pair_runs_of_equal_length(self):
        checker = load_checker()
        cases = [
            ("`foo`", "     "),
            ("`` foo ` bar ``", "               "),
            ("` `` `", "      "),
            ("``foo`bar``", "           "),
            ("` foo `` bar `", "              "),
            ("``a``", "     "),
            ("`x` and `y`", "    and    "),
            # An opening run closes only on a run of the same length.
            ("`` a ``` b ``", "             "),
            ("`` x ````` y ``", "               "),
            # An unmatched run stays literal text; its characters are not new opening runs.
            ("```foo``", "```foo``"),
            ("`foo", "`foo"),
            ("`foo``bar``", "`foo       "),
            ("`foo`bar`", "     bar`"),
            ("[not a `link](/foo`)", "[not a             )"),
            ("`<a href=\"`\">`", "           \">`"),
            ("text ``` unmatched `` [c](d.md) `e`", "text ``` unmatched `` [c](d.md)    "),
        ]
        for line, expected in cases:
            with self.subTest(line=line):
                masked = checker.strip_inline_code(line)
                self.assertEqual(len(masked), len(line))
                self.assertEqual(masked, expected)

    def test_mismatched_runs_do_not_hide_or_reveal_links(self):
        checker = load_checker()
        cases = [
            # The ignored sample spans runs of 2 and 3; the link after it is outside every code span.
            ("Example `` a ``` [sample](ignored.md) `` [broken](missing.md) `tail`", ["missing.md"]),
            # A valid code sample after an unmatched longer run still hides its link.
            ("``` `[sample](ignored.md)`", []),
            ("`` [code](x.md) `` `[real](y.md)`", []),
            ("text ``` unmatched `` [c](d.md) `e`", ["d.md"]),
        ]
        for line, expected in cases:
            with self.subTest(line=line):
                self.assertEqual([t for _, _, t in checker.inline_destinations(line) if t], expected)

    def test_backslash_escapes_only_the_first_opening_backtick(self) -> None:
        checker = load_checker()
        cases = [
            (r"\``[x](missing.md)`", []),
            (r"\`[x](outside.md)`", ["outside.md"]),
            (r"\\``[x](inside.md)``", []),
            (r"\\\``[x](inside.md)`", []),
            (r"`[x](inside.md)\` [real](outside.md)", ["outside.md"]),
            (r"`[x](outside.md)\``", ["outside.md"]),
            (r"\``[x](inside.md)\` [real](outside.md)", ["outside.md"]),
        ]
        for line, expected in cases:
            with self.subTest(line=line):
                self.assertEqual(
                    [target for _, _, target in checker.inline_destinations(line)],
                    expected,
                )

    def test_escaped_backticks_respect_inline_token_order(self) -> None:
        checker = load_checker()
        cases = [
            (
                r'[x](ok.md "example \``") [broken](missing.md) `tail',
                ["ok.md", "missing.md"],
            ),
            (
                r"[x](<file\``.md>) [broken](missing.md) `tail",
                [r"file\``.md", "missing.md"],
            ),
            (
                r"[x](<folder name/file(\``.md>) [y](b.md) `tail",
                [r"folder name/file(\``.md", "b.md"],
            ),
            (r"[x](<file)\``.md>) [y](b.md) `tail", [r"file)\``.md", "b.md"]),
            (r'[x](url(1).md "example ) \``") [y](b.md) `tail', ["url(1).md", "b.md"]),
            (r'[x](url(1).md "example ( \``") [y](b.md) `tail', ["url(1).md", "b.md"]),
            (
                r'<span title="> example \``"></span> [broken](missing.md) `tail',
                ["missing.md"],
            ),
            (r"Example <!-- \`` --> [y](b.md) `tail", ["b.md"]),
            (r"Example <!-- a -- \`` --> [y](b.md) `tail", ["b.md"]),
            (r"Example <?sample \`` ?> [y](b.md) `tail", ["b.md"]),
            (r"Example <![CDATA[\``]]> [y](b.md) `tail", ["b.md"]),
            (r"Example <!DOCTYPE \``> [y](b.md) `tail", ["b.md"]),
            (r"Example <?sample \`` > [ignored](inside.md) `tail", []),
            (r"Example <![CDATA[\``]> [ignored](inside.md) `tail", []),
            (r"Example <!sample \``> [ignored](inside.md) `tail", []),
            (r"[x](bad title \\` ) [ignored](inside.md) `tail", []),
            (r"< not html \``> [ignored](inside.md) `tail", []),
            (r'](fake.md "example \``") [ignored](inside.md) `tail', []),
            (r'[x](guide.md "malformed \`` [ignored](inside.md) `tail', []),
            (r'`prefix <span title="` example \``"> [ignored](inside.md) `tail', []),
            (
                r'`prefix [x](a.md "inside ` example \``") [ignored](inside.md) `tail',
                [],
            ),
            (
                r'`<span title="example \``"></span> [ignored](inside.md)` [after](after.md)',
                ["after.md"],
            ),
        ]
        for line, expected in cases:
            with self.subTest(line=line):
                self.assertEqual(checker.extract_inline_links(line), expected)
                self.assertEqual(len(checker.strip_inline_code(line)), len(line))

    def test_cli_reports_only_links_outside_code_spans(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            page = root / "index.md"
            cases = [
                (r"\``[x](ignored.md)`", "0 relative links: 0 broken", []),
                (
                    r'[x](index.md "example \``") [broken](missing.md) `tail',
                    "2 relative links: 1 broken",
                    ["missing.md (missing target)"],
                ),
                ("Example `` a ``` [sample](ignored.md) `` [broken](missing.md) `tail`\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("``` `[sample](ignored.md)`\n",
                 "0 relative links: 0 broken", []),
                ("Note[^1].\n\n[^1]: See [page](missing.md).\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("1. item\n\n    ```\n    [sample](ignored.md)\n    ```\n\n[broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("- item\n\n    ```\n    [sample](ignored.md)\n\n[broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("- item\n\n      ```\n\n  [broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("- item\n\n    ```\n      ```\n    [sample](ignored.md)\n    ```\n\n  [broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("1. item\n    - nested\n\n        ```\n        [sample](ignored.md)\n        ```\n\n    ```\n    [sample](ignored.md)\n    ```\n\n[broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("- item\n\n  text\n\n  ```\n  [sample](ignored.md)\n\n[broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("- item\n\n    ```\n  [sample](ignored.md)\n    ```\n\n  [broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("1. ~~~md\n    [sample](ignored.md)\n    ~~~\n    [broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("- item\n  continuation\n\n      [sample](ignored.md)\n\n  [broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("-\titem\n\n    [broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("* * *\n\n  ~~~md\n[sample](ignored.md)\n  ~~~\n[broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
                ("1. item\n\n    ```\n        ```\n    [sample](ignored.md)\n    ```\n\n    [broken](missing.md)\n",
                 "1 relative links: 1 broken", ["missing.md (missing target)"]),
            ]
            for text, summary, lines in cases:
                with self.subTest(text=text):
                    page.write_text(text, encoding="utf-8")
                    result = subprocess.run(
                        [sys.executable, "-B", str(CHECKER), str(page)],
                        capture_output=True,
                        text=True,
                        check=False,
                    )
                    self.assertEqual(result.returncode, 1 if lines else 0, result.stdout + result.stderr)
                    self.assertIn(summary, result.stdout)
                    for line in lines:
                        self.assertIn(line, result.stdout)
                    if not lines:
                        self.assertNotIn("ignored.md", result.stdout)


    def test_unquoted_id(self):
        with tempfile.TemporaryDirectory() as folder:
            page = Path(folder) / "page.md"
            page.write_text('<a id=foo></a>\n\n[Go](#foo)\n', encoding="utf-8")
            result = subprocess.run(
                [sys.executable, "-B", str(CHECKER), str(page)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_bold_setext(self):
        with tempfile.TemporaryDirectory() as folder:
            page = Path(folder) / "page.md"
            page.write_text("**Title**\n===\n\n[Go](#title)\n", encoding="utf-8")
            result = subprocess.run(
                [sys.executable, "-B", str(CHECKER), str(page)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_list_indented_code(self):
        with tempfile.TemporaryDirectory() as folder:
            page = Path(folder) / "page.md"
            page.write_text("-     [x](bad.md)\n", encoding="utf-8")
            result = subprocess.run(
                [sys.executable, "-B", str(CHECKER), str(page)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("0 relative links: 0 broken", result.stdout)

    def test_quoted_fence(self):
        with tempfile.TemporaryDirectory() as folder:
            page = Path(folder) / "page.md"
            page.write_text("> ~~~\n> [x](bad.md)\n> ~~~\n\n[broken](missing.md)\n", encoding="utf-8")
            result = subprocess.run(
                [sys.executable, "-B", str(CHECKER), str(page)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("1 relative links: 1 broken", result.stdout)
            self.assertIn("missing.md (missing target)", result.stdout)
            self.assertNotIn("bad.md", result.stdout)


if __name__ == "__main__":
    unittest.main()
