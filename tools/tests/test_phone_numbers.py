import importlib.machinery
import importlib.util
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("phone_numbers_tool", str(TOOLS / "phone-numbers"))
spec = importlib.util.spec_from_loader(loader.name, loader)
tool = importlib.util.module_from_spec(spec)
loader.exec_module(tool)

EXPECTED = r'''let phoneNumberTable: [Int: String] = [
    7: #"RU/80\d{8}|9\d{9}/KZ/7\d*;8;;[789]\d{9};;;(\d{3})(\d{3})(\d{4});$1 $2-$3"#,
    54: #"AR;0(?:11)?(15)?;9;;;1;(\d{2})(\d{4})(\d{4});$1 $2-$3;9;(9)(\d{2})(\d{4})(\d{4});$2 15-$3-$4"#,
    99: #"AA/1\d{7}|2\d{7}|(?=(?:[0-5]\d{7})$)(?:6\d{7}|7\d{7})/BB/(?:8|9[01])\d*;0|9(?:1)?;;[0-5]\d{7};;;(\d{4})(\d{4});$1-$2"#,
    800: #"001;;;; ext ;;(\d{4})(\d{4});$1 $2"#,
]
'''

RUST_EXPECTED = r'''pub(crate) static ROWS: &[(u16, &str)] = &[
    (7, r"RU/80\d{8}|9\d{9}/KZ/7\d*;8;;[789]\d{9};;;(\d{3})(\d{3})(\d{4});$1 $2-$3"),
    (54, r"AR;0(?:11)?(15)?;9;;;1;(\d{2})(\d{4})(\d{4});$1 $2-$3;9;(9)(\d{2})(\d{4})(\d{4});$2 15-$3-$4"),
    (
        99,
        r"AA/1\d{7}|2\d{7}|(?=(?:[0-5]\d{7})$)(?:6\d{7}|7\d{7})/BB/(?:8|9[01])\d*;0|9(?:1)?;;[0-5]\d{7};;;(\d{4})(\d{4});$1-$2",
    ),
    (800, r"001;;;; ext ;;(\d{4})(\d{4});$1 $2"),
];
'''


def quoted(text):
    return "nil" if text is None else '@"' + text.replace("\\", "\\\\") + '"'


def region(name, general, formats, possible=r"\d{8,11}", prefix=None, rule=None, leading=None, extension=None, international=(), **numbers):
    lines = [f"@implementation NBPhoneMetadata{name}", "- (id)init", "{"]
    for kind in ("generalDesc", *tool.KINDS):
        pattern = general if kind == "generalDesc" else numbers.get(kind, "NA")
        lengths = "NA" if pattern == "NA" else possible
        lines.append(f"        self.{kind} = [[NBPhoneNumberDesc alloc] initWithNationalNumberPattern:{quoted(pattern)} withPossibleNumberPattern:{quoted(lengths)} withExample:nil];")
    for field, text in {"nationalPrefixForParsing": prefix, "nationalPrefixTransformRule": rule, "leadingDigits": leading, "preferredExtnPrefix": extension}.items():
        lines.append(f"        self.{field} = {quoted(text)};")
    lines.append("        self.sameMobileAndFixedLinePattern = NO;")
    for kind, rules in (("numberFormats", formats), ("intlNumberFormats", international)):
        lines.append(f"        NSMutableArray *{kind}_FormatArray = [[NSMutableArray alloc] init];")
        for index, (leadings, pattern, template) in enumerate(rules):
            rule = f"{kind}{index}"
            lines.append(f"        NSMutableArray *{rule}_patternArray = [[NSMutableArray alloc] init];")
            lines += [f"        [{rule}_patternArray addObject:{quoted(text)}];" for text in leadings]
            lines.append(f"        NBNumberFormat *{rule} = [[NBNumberFormat alloc] initWithPattern:{quoted(pattern)} withFormat:{quoted(template)} withLeadingDigitsPatterns:{rule}_patternArray withNationalPrefixFormattingRule:nil whenFormatting:NO withDomesticCarrierCodeFormattingRule:nil];")
            lines.append(f"        [{kind}_FormatArray addObject:{rule}];")
    return "\n".join([*lines, "}", "@end", ""])


REGIONS = {
    "RU": region("RU", r"[789]\d{9}", [([], r"(\d{3})(\d{3})(\d{4})", "$1 $2-$3")], prefix="8", mobile=r"9\d{9}", tollFree=r"80\d{8}|800\d{7}"),
    "KZ": region("KZ", r"7\d{9}", [], leading="7"),
    "AR": region("AR", r"[19]\d{9,10}", [(["1"], r"(\d{2})(\d{4})(\d{4})", "$1 $2-$3"), (["91", "9"], r"(9)(\d{2})(\d{4})(\d{4})", "$2 15-$3-$4")],
                 prefix="0(11)?(15)?", rule="9$2"),
    "800": region("800", r"\d{8}", [([], r"(\d{4})(\d{4})", "$1 $2")], extension=" ext "),
    "AA": region("AA", r"[0-5]\d{7}", [([], r"(\d{8})", "$1")], prefix="0|9(1)?", international=[([], r"(\d{4})(\d{4})", "$1-$2")],
                 tollFree=r"1\d{7}", uan=r"1\d{7}|2\d{7}", mobile=r"6\d{7}|7\d{7}"),
    "BB": region("BB", r"[89]\d{7}", [], leading="8|9[01]"),
}
CODES = [("800", "001"), ("7", "RU"), ("7", "KZ"), ("54", "AR"), ("99", "AA"), ("99", "BB")]


class PhoneNumbersTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.metadata = self.root / tool.METADATA
        self.metadata.mkdir(parents=True)
        self.table = self.root / tool.TABLE
        self.table.parent.mkdir(parents=True)
        self.rust_table = self.root / tool.RUST_TABLE
        self.rust_table.parent.mkdir(parents=True)
        (self.root / "tools").mkdir()
        (self.root / "tools/phone-numbers").write_bytes((TOOLS / "phone-numbers").read_bytes())
        self.write()

    def write(self, codes=CODES, **changed):
        (self.metadata / "NBMetadataCore.m").write_text("\n".join({**REGIONS, **changed}.values()))
        (self.metadata / "NBMetadataCoreMapper.m").write_text("".join(f'        [countryCode{code}Array addObject:@"{name}"];\n' for code, name in codes))

    def run_tool(self, *arguments):
        result = subprocess.run([sys.executable, "-B", str(self.root / "tools/phone-numbers"), *arguments], capture_output=True, text=True)
        return result.returncode, result.stdout + result.stderr

    def test_writes_the_tables_in_the_order_of_the_calling_codes(self):
        self.assertEqual(self.run_tool()[0], 0)
        self.assertEqual(self.table.read_text(), EXPECTED)
        self.assertEqual(self.rust_table.read_text(), RUST_EXPECTED)
        self.assertEqual(self.run_tool("--check"), (0, f"{tool.TABLE} is up to date: 4 calling codes\n{tool.RUST_TABLE} is up to date: 4 calling codes\n"))

    def test_a_row_of_rust_is_as_wide_as_its_formatter_allows(self):
        width = tool.RUST_WIDTH - len('    (7, r""),')
        self.assertEqual(tool.rust_row(7, "1" * width).count("\n"), 1)
        self.assertEqual(tool.rust_row(7, "1" * (width + 1)).count("\n"), 4)

    def test_check_reports_an_old_table_and_leaves_it_alone(self):
        self.assertIn("out of date", self.run_tool("--check")[1])
        self.table.write_text(EXPECTED.replace("KZ", "UZ"))
        code, output = self.run_tool("--check")
        self.assertEqual(code, 1)
        self.assertIn("out of date", output)
        self.assertIn("UZ", self.table.read_text())
        self.table.write_bytes(EXPECTED.replace("\n", "\r\n").encode())
        self.assertIn("out of date", self.run_tool("--check")[1])
        self.table.write_text(EXPECTED)
        self.rust_table.write_text(RUST_EXPECTED.replace("KZ", "UZ"))
        code, output = self.run_tool("--check")
        self.assertEqual(code, 1)
        self.assertIn(f"{tool.RUST_TABLE} is out of date", output)
        self.assertIn("UZ", self.rust_table.read_text())

    def test_reads_another_folder(self):
        other = self.root / "other"
        self.metadata.rename(other)
        self.assertIn("git submodule update --init -- submodules/telegram-ios", self.run_tool()[1])
        self.assertEqual(self.run_tool("--metadata", str(other))[0], 0)
        self.assertEqual(self.table.read_text(), EXPECTED)

    def test_refuses_metadata_the_table_cannot_express(self):
        broken = {
            "no metadata for UA": {"codes": [*CODES, ("380", "UA")]},
            "no calling code for AA, BB": {"codes": CODES[:4]},
            "fixed lines and mobiles differ": {"RU": REGIONS["RU"].replace("= NO;", "= YES;")},
            "mobile has numbers of an impossible length": {"RU": region("RU", r"\d{9}", [], possible=r"\d{10}", mobile=r"9\d{8}")},
            "tollFree has numbers of an impossible length": {"RU": REGIONS["RU"].replace(quoted(r"\d{8,11}"), quoted(r"\d{9}"), 1)},
            "the general pattern has numbers of an impossible length": {"RU": region("RU", r"\d{7}", [], mobile=r"9\d{8}")},
            "a format has alternatives": {"800": region("800", r"\d{8}", [([], r"(\d{4})|(\d{5})", "$1")])},
            "unknown prefix rule": {"AR": region("AR", r"\d{8}", [], prefix="0(1)?(2)?", rule="9$1")},
            "a field holds the separator": {"800": region("800", r"\d{8}", [([], r"(\d{8})", "$1;")])},
            "a pattern holds the separator": {"KZ": region("KZ", r"7\d{9}", [], leading="7/8")},
            "can't read 9": {"RU": region("RU", r"\d{9}", [], mobile=r"9\d+")},
            "bad character range": {"RU": region("RU", r"\d{9}", [], mobile=r"9[9-0]\d{7}")},
            "missing )": {"800": region("800", r"\d{8}", [([], r"(\d{8}", "$1")])},
        }
        for message, change in broken.items():
            with self.subTest(message):
                self.write(**change)
                code, output = self.run_tool()
                self.assertEqual(code, 1)
                self.assertIn(message, output)
                self.assertFalse(self.table.exists() or self.rust_table.exists())

    def test_refuses_lines_it_cannot_read(self):
        broken = {
            "RU: can't read leadingDigits": ("RU", "self.leadingDigits = nil", "self.leadingDigits = none"),
            "RU: can't read mobile": ("RU", "self.mobile = [[NBPhoneNumberDesc alloc] init", "self.mobile = [NBPhoneNumberDesc new"),
            "RU: can't read the formats": ("RU", " withFormat:", "\n withFormat:"),
            "AR: can't read the leading digits": ("AR", '_patternArray addObject:@"91"]', '_patternArray addObject: @"91"]'),
            "can't read the regions": ("KZ", "@end", "@ends"),
        }
        for message, (name, old, new) in broken.items():
            with self.subTest(message):
                self.assertIn(old, REGIONS[name])
                self.write(**{name: REGIONS[name].replace(old, new, 1)})
                code, output = self.run_tool()
                self.assertEqual(code, 1)
                self.assertIn(message, output)

    def test_compares_patterns_by_the_numbers_they_accept(self):
        self.assertTrue(tool.within(r"7[1-3]\d", r"7\d{2}"))
        self.assertFalse(tool.within(r"7\d{2}", r"7[1-3]\d"))
        self.assertTrue(tool.within("(?:12|34)?", "(?:|12|34|56)"))
        self.assertTrue(tool.within("(?:1{2,3}){2}", "1{4,6}"))
        self.assertFalse(tool.within("1{4,7}", "(?:1{2,3}){2}"))
        self.assertTrue(tool.within(r"5\d{0,3}", r"5\d*"))
        self.assertTrue(tool.within("1{3}", "1{2,}"))
        self.assertFalse(tool.within("1{2,}", "1{2}"))
        self.assertTrue(tool.within("(?:1?2?)*3", "[12]*3"))
        self.assertTrue(tool.overlaps("0[1-5]", "0[5-9]"))
        self.assertFalse(tool.overlaps("0[1-4]", "0[5-9]"))

    def test_row_rejects_individually_invalid_format_patterns(self):
        region = {
            "nationalPrefixForParsing": None,
            "preferredExtnPrefix": None,
            "intlNumberFormats": [],
            "numberFormats": [("(", "1)", "$1")],
        }
        with self.assertRaises(re.error):
            tool.row([("X", region)])

    def test_read_metadata_accepts_tab_indented_calling_code(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            (folder / "NBMetadataCore.m").write_text("@implementation NBPhoneMetadataX\n@end\n", encoding="utf-8")
            (folder / "NBMetadataCoreMapper.m").write_text('\t[countryCode2Array addObject:@"X"];\n', encoding="utf-8")
            with patch.dict(tool.read_metadata.__globals__, read_region=lambda *args: {}):
                self.assertEqual(tool.read_metadata(folder), {2: [("X", {})]})


if __name__ == "__main__":
    unittest.main()
