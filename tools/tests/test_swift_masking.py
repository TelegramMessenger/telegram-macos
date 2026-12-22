import importlib.machinery
import importlib.util
import sys
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(TOOLS))

import swift_masking

loader = importlib.machinery.SourceFileLoader("tgprecommit", str(TOOLS / "tgprecommit"))
spec = importlib.util.spec_from_loader("tgprecommit", loader)
tgprecommit = importlib.util.module_from_spec(spec)
loader.exec_module(tgprecommit)


def masked_lines(lines, mask_comments=True):
    masker = swift_masking.Masker(mask_comments=mask_comments)
    return [masker.feed(line) for line in lines]


def comment_kinds(lines, suffix=".swift"):
    return [tgprecommit.comment_problem(masked, suffix) for masked in masked_lines(lines, mask_comments=False)]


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


class CommentProblemTests(unittest.TestCase):
    def test_interpolation_with_a_block_comment_marker_is_not_a_comment(self):
        self.assertEqual(comment_kinds(['let s = "\\(foo("/*"))"']), [None])

    def test_multiline_string_lines_starting_with_slashes_are_not_comments(self):
        self.assertEqual(comment_kinds(['let s = """', '// text', '"""']), [None, None, None])

    def test_a_regex_literal_containing_slashes_is_not_a_comment(self):
        self.assertEqual(comment_kinds(["let r = #/https://example/#"]), [None])
        self.assertEqual(comment_kinds(["let r = #/", "// note", "/#"]), [None, None, None])

    def test_real_comments_are_still_reported(self):
        self.assertEqual(comment_kinds(["let a = 1 // note"]), ["comment"])
        self.assertEqual(comment_kinds(["/* note */ let a = 1"]), ["block comment"])
        self.assertEqual(comment_kinds(["/* note */"], ".loom"), [None])

    def test_comment_markers_allowlist_is_unchanged(self):
        self.assertEqual(comment_kinds(["//TODOLANG key"]), [None])
        self.assertEqual(comment_kinds(["let a = 1 //TODOLANG key"]), [None])
        self.assertEqual(comment_kinds(["//TODOLOOM(chat-list)"]), [None])
        self.assertEqual(comment_kinds(["// swift-tools-version:5.9"]), [None])
        self.assertEqual(comment_kinds(["// note"]), ["comment"])

    def test_code_after_strings_keeps_its_comment_detection(self):
        self.assertEqual(comment_kinds(['let s = "//" // real']), ["comment"])
        self.assertEqual(comment_kinds(['let s = "/*"']), [None])
        self.assertEqual(comment_kinds(['let s = #"//"#']), [None])

    def test_comments_inside_interpolation_are_not_reported(self):
        self.assertEqual(comment_kinds(['let s = "\\(foo(/* hidden */ bar()))"', 'let t = "\\(bar(// hidden', '()))"']),
                         [None, None, None])
        self.assertEqual(comment_kinds(['let s = "\\(foo())" // real']), ["comment"])

    def test_a_typical_loom_line_keeps_its_string_masked_and_reports_its_comment(self):
        line = 'func urlPrefix() = prefixConfig == nil ? "https://t.me/" : string(prefixConfig)'
        self.assertEqual(comment_kinds([line], ".loom"), [None])
        self.assertEqual(comment_kinds(['Text(text: "https://t.me") // note'], ".loom"), ["comment"])
        self.assertEqual(comment_kinds(['Text(text: "https://t.me") //TODOLANG key'], ".loom"), [None])


class FakeChange:
    def __init__(self, lines):
        self.lines = lines

    def paths(self, suffixes=None, include_deleted=False):
        return ["packages/Demo/Sources/Demo/File.swift"]

    def added_lines(self, path):
        return list(self.lines)


class FakeReport:
    def __init__(self):
        self.status = None
        self.details = []

    def add(self, name, status, details=()):
        self.status = status
        self.details = list(details)


class HunkResetTests(unittest.TestCase):
    def check(self, lines):
        report = FakeReport()
        tgprecommit.check_comments(FakeChange(lines), report)
        return report.status, report.details

    def test_contiguous_added_lines_share_the_masker_state(self):
        self.assertEqual(self.check([(1, 'let s = """'), (2, "// text"), (3, '"""')]), ("ok", []))

    def test_a_new_hunk_starts_in_code_again(self):
        self.assertEqual(self.check([(1, 'let s = """'), (10, "let a = 1 // note")]),
                         ("FAIL", ["packages/Demo/Sources/Demo/File.swift:10: comment: let a = 1 // note"]))

    def test_an_unterminated_block_comment_does_not_hide_the_next_hunk(self):
        status, details = self.check([(4, "/* hidden"), (20, "let a = 1 // note")])
        self.assertEqual(status, "FAIL")
        self.assertIn("packages/Demo/Sources/Demo/File.swift:20: comment: let a = 1 // note", details)
        self.assertEqual(len(details), 2)


if __name__ == "__main__":
    unittest.main()
