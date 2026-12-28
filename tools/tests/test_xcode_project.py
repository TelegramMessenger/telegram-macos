import sys
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(TOOLS))

from xcode_project import OpenStepPlistError, load, loads


class XcodeProjectTests(unittest.TestCase):
    def test_openstep_values(self):
        value = loads('''// !$*UTF8*$!
{
    archiveVersion = 1;
    objects = {
        ABC123 /* comment */ = {isa = PBXNativeTarget; name = "Telegram \\"Share\\""; shellScript = "one\\ntwo"; };
    };
    inputPaths = (
        "$(SRCROOT)/scripts/prepare-telegram-api.py",
        /bin/sh,
    );
    empty = ();
    data = <0aff10>;
}
''')
        self.assertEqual(value["archiveVersion"], "1")
        target = value["objects"]["ABC123"]
        self.assertEqual(target["isa"], "PBXNativeTarget")
        self.assertEqual(target["name"], 'Telegram "Share"')
        self.assertEqual(target["shellScript"], "one\ntwo")
        self.assertEqual(value["inputPaths"], ["$(SRCROOT)/scripts/prepare-telegram-api.py", "/bin/sh"])
        self.assertEqual(value["empty"], [])
        self.assertEqual(value["data"], b"\x0a\xff\x10")

    def test_repository_project_is_a_native_target_graph(self):
        project = load(TOOLS.parent / "Telegram.xcodeproj/project.pbxproj")
        objects = project["objects"]
        self.assertIn(project["rootObject"], objects)
        targets = [value for value in objects.values() if value.get("isa") == "PBXNativeTarget" and value.get("name") == "Telegram"]
        self.assertEqual(len(targets), 1)
        self.assertTrue(targets[0]["buildPhases"])

    def test_rejects_truncated_input(self):
        with self.assertRaises(ValueError):
            loads("{a = (1, 2)")

    def test_decodes_utf16_surrogate_pairs_and_rejects_unpaired_surrogates(self):
        self.assertEqual(loads(r'{"\UD83D\UDE80" = a; }')["🚀"], "a")
        with self.assertRaises(ValueError):
            loads(r'{a = "\UD83D"; }')

    def test_rejects_malformed_unicode_escapes(self):
        self.assertEqual(loads(r'"\U0041"'), "A")
        for text in (r'"\U"', r'"\U12"', r'"\U0_41"', r'"\U+041"', r'"\U 041"'):
            with self.subTest(text=text):
                with self.assertRaisesRegex(OpenStepPlistError, "invalid Unicode escape"):
                    loads(text)

    def test_excessive_nesting_is_a_plist_error(self):
        depth = sys.getrecursionlimit()
        for text in ("(" * depth, "{a=" * depth):
            with self.subTest(prefix=text[:4]):
                with self.assertRaisesRegex(OpenStepPlistError, "nesting too deep"):
                    loads(text)
