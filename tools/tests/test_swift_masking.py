import sys
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(TOOLS))

import swift_masking

def masked_lines(lines, mask_comments=True):
    masker = swift_masking.Masker(mask_comments=mask_comments)
    return [masker.feed(line) for line in lines]


class MaskSourceTests(unittest.TestCase):
    def assert_preserves_layout(self, source, masked):
        self.assertEqual(len(masked), len(source))
        self.assertEqual(masked.count("\n"), source.count("\n"))
        self.assertEqual([len(line) for line in masked.split("\n")], [len(line) for line in source.split("\n")])

    def test_line_and_nested_block_comments_are_masked(self):
        source = "let a = 1 // NSSound.beep()\n/* outer /* NSScreen.main */ still */ let b = 2\n"
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("NSSound", masked)
        self.assertNotIn("NSScreen", masked)
        self.assertNotIn("still", masked)
        self.assertNotIn("//", masked)
        self.assertNotIn("/*", masked)
        self.assertIn("let b = 2", masked)

    def test_regular_strings_hide_escaped_quotes_and_comment_markers(self):
        source = 'let s = "a \\" // NSSound"\nlet after = NSScreen.main\n'
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("NSSound", masked)
        self.assertNotIn("//", masked)
        self.assertIn("let after = NSScreen.main", masked)

    def test_multiline_strings_mask_content_until_the_closing_delimiter(self):
        source = 'let s = """\n// NSSound.beep()\nstill NSScreen.main\n"""\nNSCursor.arrow.set()\n'
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("NSSound", masked)
        self.assertNotIn("NSScreen", masked)
        self.assertIn("NSCursor.arrow.set()", masked)

    def test_raw_strings_hide_escaped_quotes_and_comment_markers(self):
        source = 'let a = #"quote \\#" still // NSSound"#\nlet b = ##"deep "# still NSScreen"##\nlet c = NSSound.beep()\n'
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertEqual(masked.count("NSSound"), 1)
        self.assertNotIn("NSScreen", masked)
        self.assertIn("let c = NSSound.beep()", masked)

    def test_raw_multiline_strings_mask_content(self):
        source = 'let s = ##"""\n// NSSound.beep()\n"""##\nNSScreen.main\n'
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("NSSound", masked)
        self.assertIn("NSScreen.main", masked)

    def test_interpolation_keeps_its_code_visible(self):
        source = 'let s = "value: \\(NSSound.beep())"\n'
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertIn("NSSound", masked)

    def test_strings_nested_inside_interpolation_are_masked(self):
        source = 'let s = "\\(foo("/*"))"\nlet t = "\\(bar("\\(NSMenu()))"))"\n'
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("/*", masked)
        self.assertEqual(masked.count("NSMenu"), 1)

    def test_raw_string_interpolation_requires_matching_hashes(self):
        source = 'let a = #"\\#(NSSound.beep())"#\nlet b = #"\\(NSScreen.main)"#\n'
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertIn("NSSound", masked)
        self.assertNotIn("NSScreen", masked)

    def test_extended_regex_literals_mask_their_contents_only(self):
        source = "let r = #/https://example/#; NSWorkspace.shared.open(url)\nlet s = ##/a//b/##; NSSound.beep()\n"
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("https", masked)
        self.assertNotIn("a//b", masked)
        self.assertIn("NSWorkspace.shared.open(url)", masked)
        self.assertIn("NSSound.beep()", masked)

    def test_extended_regex_literals_can_span_lines(self):
        source = "let r = #/\n// NSSound.beep()\n/#\nNSScreen.main\n"
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("NSSound", masked)
        self.assertIn("NSScreen.main", masked)

    def test_division_stays_visible_code(self):
        source = "let half = total / 2; NSSound.beep()\n"
        self.assertIn("NSSound.beep()", swift_masking.mask_source(source))

    def test_bare_regex_in_an_expression_does_not_hide_following_code(self):
        source = r"let r = /a\/b; import Postbox; rest/; let next = match(/NSWindow/)"
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("Postbox", masked)
        self.assertNotIn("NSWindow", masked)
        self.assertIn("let next = match(", masked)

    def test_returned_bare_regex_preserves_following_code(self):
        source = (
            "func pattern() { return /a; import Postbox; rest/ }\n"
            "func another() { return\t/NSWindow/ }\n"
            "import Postbox\n"
        )
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("NSWindow", masked)
        self.assertEqual(masked.count("import Postbox"), 1)
        self.assertTrue(masked.endswith("import Postbox\n"))

    def test_return_identifier_and_division_stay_visible(self):
        for expression in ("return value/divisor/other", "value.return/divisor/other"):
            self.assertEqual(swift_masking.mask_source(expression), expression)

    def test_ternary_bare_regex_preserves_other_code(self):
        source = (
            "let pattern = flag ? /a; import Postbox; rest/ : /NSWindow/\n"
            "let quotient = flag ? total/divisor/scale : 0\n"
            "let fallback = number ?? total/divisor/scale\n"
            "import Postbox\n"
        )
        masked = swift_masking.mask_source(source)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("NSWindow", masked)
        self.assertEqual(masked.count("import Postbox"), 1)
        self.assertEqual(masked.count("total/divisor/scale"), 2)

    def test_division_and_unclosed_slashes_do_not_start_a_regex(self):
        for line in ("let a = x/y; visible(); let b = x/y", "let r = /missing; visible()", "let r = / first; visible() /"):
            self.assertEqual(swift_masking.mask_source(line), line)

    def test_comments_inside_interpolation_stay_masked_without_comment_masking(self):
        source = 'let s = "\\(foo(/* hidden */ bar()))" // real\n'
        masked = swift_masking.mask_source(source, mask_comments=False)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("/*", masked)
        self.assertNotIn("hidden", masked)
        self.assertIn("// real", masked)

    def test_line_comments_inside_interpolation_stay_masked_without_comment_masking(self):
        source = 'let s = "\\(foo(// hidden\n()))" // real\n'
        masked = swift_masking.mask_source(source, mask_comments=False)
        self.assert_preserves_layout(source, masked)
        self.assertNotIn("hidden", masked)
        self.assertEqual(masked.count("//"), 1)
        self.assertIn("// real", masked)


class MaskerStreamTests(unittest.TestCase):
    def test_a_line_comment_ends_with_its_line(self):
        masked = masked_lines(["let a = 1 // NSSound.beep()", "let b = NSSound.beep()"])
        self.assertEqual(masked[0].strip(), "let a = 1")
        self.assertIn("NSSound.beep()", masked[1])

    def test_multiline_string_state_carries_across_feeds(self):
        masked = masked_lines(['let s = """', '// NSSound.beep()', '"""', 'let x = 1 // note'], mask_comments=False)
        self.assertEqual(masked[1].strip(), "")
        self.assertEqual(masked[3], "let x = 1 // note")

    def test_block_comment_state_carries_across_feeds(self):
        masked = masked_lines(["/* start", "NSSound.beep()", "end */ NSScreen.main"])
        self.assertEqual(masked[1].strip(), "")
        self.assertNotIn("end", masked[2])
        self.assertIn("NSScreen.main", masked[2])

    def test_a_new_masker_starts_in_code(self):
        self.assertEqual(swift_masking.Masker(mask_comments=False).feed("// note"), "// note")


if __name__ == "__main__":
    unittest.main()
