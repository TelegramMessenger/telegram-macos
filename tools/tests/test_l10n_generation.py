import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(TOOLS))

from l10n_catalog import Catalog, CatalogError, ENGLISH_CATALOG, parameter_types
from l10n_generate import hash_arguments, is_generated, localization_hash, render


class LocalizationGeneratorTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "tools").mkdir()
        for name in ("l10n", "checkout_links.py", "l10n_catalog.py", "l10n_generate.py", "l10n_source.py"):
            shutil.copy2(TOOLS / name, self.root / "tools" / name)
        self.catalog_path = self.root / ENGLISH_CATALOG
        self.catalog_path.parent.mkdir(parents=True)

    def catalog(self, source):
        self.catalog_path.write_text(source, encoding="utf-16")

    def target(self, name, *, loom=False):
        package = self.root / "packages" / name
        source = package / "Sources" / name
        source.mkdir(parents=True)
        loom_config = ', exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]' if loom else ''
        (package / "Package.swift").write_text(f'let package = Package(name: "{name}", targets: [.target(name: "{name}"{loom_config})])')
        if loom:
            (source / "Loom").mkdir()
        return source

    def run_tool(self, *args, expected=0):
        result = subprocess.run([sys.executable, "-B", str(self.root / "tools/l10n"), *args], capture_output=True, text=True)
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        return result

    def test_named_positional_arguments_use_catalog_annotations(self):
        self.catalog('// l10n-params: sender, amount\n"Chat.Invoice" = "%2$d from %1$@";\n')
        catalog = Catalog.load(self.catalog_path)
        entry = catalog.entries["Chat.Invoice"]
        self.assertEqual(entry.typed, "chat.invoice")
        self.assertEqual([(param.label, param.type) for param in entry.params], [("sender", "String"), ("amount", "Int")])
        self.catalog_path.write_text('"Chat.Invoice" = "%@";', encoding="utf-8")
        with self.assertRaisesRegex(CatalogError, "UTF-16"):
            Catalog.load(self.catalog_path)

    def test_duplicate_catalog_keys_are_rejected(self):
        for duplicate in (
            '"Chat.Invoice" = "%@";\n"Chat.Invoice" = "%@";\n',
            '"Chat.Invoice" = "%@";\n"Chat.Invoice" = "%d";\n',
        ):
            with self.subTest(duplicate=duplicate):
                self.catalog(duplicate)
                with self.assertRaisesRegex(CatalogError, "already defined on line 1"):
                    Catalog.load(self.catalog_path)
        self.catalog('"Chat.Title" = "Title";\n"Chat.Invoice" = "%@";\n"Chat.Invoice" = "%@";\n')
        result = self.run_tool("gen", "--check", expected=1)
        self.assertIn("Localizable.strings:3: duplicate localization key 'Chat.Invoice' already defined on line 2", result.stderr)
        localized = self.root / "TelegramShare/de.lproj/Localizable.strings"
        localized.parent.mkdir(parents=True)
        localized.write_text('"ShareExtension.Label" = "A";\n"ShareExtension.Label" = "B";\n', encoding="utf-16")
        self.catalog('"ShareExtension.Label" = "A";\n')
        result = self.run_tool("gen", "--check", "--check-translations", expected=1)
        self.assertIn("de.lproj", result.stderr)
        self.assertIn(":2: duplicate localization key 'ShareExtension.Label' already defined on line 1", result.stderr)

    def test_a_text_with_the_name_of_a_plural_is_rejected(self):
        plural = '"Poll.Votes_one" = "%d vote";\n"Poll.Votes_other" = "%d votes";\n'
        for source, line in (
            (plural + '"Poll.Votes" = "Votes";\n', 3),
            ('"Poll.Votes" = "Votes";\n' + plural, 1),
            (plural + '// l10n-accessor: title\n"Poll.Votes" = "Votes";\n', 4),
        ):
            with self.subTest(source=source):
                self.catalog(source)
                result = self.run_tool("gen", "--check", expected=1)
                self.assertIn(f"Localizable.strings:{line}: 'Poll.Votes' is also the name of the plural 'Poll.Votes_other'", result.stderr)
        self.catalog(plural + '"Poll.VotesTitle" = "Votes";\n')
        self.run_tool("gen", "--check")

    def test_localization_hash_matches_prehashed_localization_constants(self):
        # the same keys and hashes are asserted against the runtime table in packages/Localization/Tests/LocalizationTests/PrehashedLocalizationTests.swift
        for key, expected in (
            ("", 0x7D0CAE22B0AFC763),
            ("App", 0x66A9F0C495DE30B7),
            ("App.Zero", 0xF631BA8F0F218F37),
            ("App.Format", 0x17A280197E3EF5DA),
            ("Very.Long.Key.For.The.English.Fallback", 0xCCBFA987AAC30B79),
            ("App.Missing", 0xB415773069432358),
            ("App.Empty", 0x55B803C747FA50FF),
            ("Live.Title", 0xF80B4710119E4702),
            ("Live.Added", 0x7D02D8F7E8C56318),
        ):
            with self.subTest(key=key):
                self.assertEqual(localization_hash(key), expected)
        for label, expected in (
            ("zeroHolder", 0x8F6448CA26699C95),
            ("zero", 0x9DA7C5FCA5684C58),
            ("one", 0x3A6C149A92F71B17),
            ("two", 0xEF5B38431ED798F1),
            ("few", 0x93A1EB0F29DCC393),
            ("many", 0xF806C9A8D427089C),
            ("other", 0x7683F3A63A612E0B),
        ):
            with self.subTest(form=label):
                self.assertIn(f"{label}: 0x{expected:016x}", hash_arguments("Test.Count_other"))

    def test_localization_hash_matches_the_runtime_tail_load(self):
        mask = (1 << 64) - 1

        def reference(key):
            data = key.encode("utf-8")
            count = len(data)
            value = 0x243F6A8885A308D3 ^ count
            offset = 0
            while offset + 8 <= count:
                word = int.from_bytes(data[offset:offset + 8], "little")
                value = ((value ^ word) * 0x9E3779B97F4A7C15) & mask
                value ^= value >> 29
                offset += 8
            rest = count - offset
            if rest:
                if count >= 8:
                    word = int.from_bytes(data[count - 8:count], "little") >> (8 * (8 - rest))
                else:
                    word = int.from_bytes(data[offset:count], "little")
                value = ((value ^ word) * 0x9E3779B97F4A7C15) & mask
                value ^= value >> 29
            value ^= value >> 32
            value = (value * 0xD6E8FEB86659FD93) & mask
            return value ^ (value >> 32)

        for length in range(41):
            key = ("AaBbCcDdEeFfGgHh" * 3)[:length]
            with self.subTest(length=length):
                self.assertEqual(localization_hash(key), reference(key))

    def test_comments_between_catalog_entry_tokens(self):
        self.catalog(
            '// l10n-params: sender\n'
            '"Chat.Title" /* explains the key */ = // ignored "other";\n'
            '  "From %@ // chat /* literal */" /* after value\n'
            '  l10n-params: wrong */;\n'
            '"Chat.Next" = "Next";\n'
        )
        self.run_tool("gen", "--check")
        entries = Catalog.load(self.catalog_path).entries
        self.assertEqual(entries["Chat.Title"].raw.value, "From %@ // chat /* literal */")
        self.assertEqual(entries["Chat.Title"].params[0].label, "sender")
        self.assertEqual(entries["Chat.Next"].raw.line, 5)
        for malformed in (
            '"Chat.Title" // = "Not an entry";',
            '"Chat.Title" = "Title" /* missing semicolon */',
            '"Chat.Title" /* closed */ bad /* not part of comment */ = "Title";',
        ):
            with self.subTest(malformed=malformed):
                self.catalog(malformed)
                self.assertIn("expected a quoted localization key and value",
                              self.run_tool("gen", "--check", expected=1).stderr)

    def test_surrogate_escapes_in_catalog_entries(self):
        self.catalog(r'"Chat.Title" = "\UD83D\UDE00";')
        self.assertEqual(Catalog.load(self.catalog_path).entries["Chat.Title"].raw.value, "\U0001f600")
        for entry in (r'"Chat.Title" = "\UD83D";', r'"Chat.\UDE00" = "Title";'):
            with self.subTest(entry=entry):
                self.catalog('// Heading\n\n' + entry)
                result = self.run_tool("gen", "--check", expected=1)
                self.assertIn("Localizable.strings:3: unpaired UTF-16 surrogate", result.stderr)

    def test_unsafe_placeholder_layouts_are_diagnosed(self):
        for value in ("%2$@", "%1$@ + %1$@", "%1$@ %1$d", "%.2f", "%$@", "%1$d %@"):
            with self.subTest(value=value):
                self.assertTrue(parameter_types(value)[1])
        self.assertEqual(parameter_types("100% complete and %2$d for %1$@"), (("String", "Int"), []))
        self.assertEqual(parameter_types("%2$@", compatibility_key="Premium.Boarding.FileSize.Info"), (("String",), []))
        self.assertTrue(parameter_types("%2$d", compatibility_key="Premium.Boarding.FileSize.Info")[1])

    def test_renaming_switch_binding_preserves_accessors_in_later_cases(self):
        self.catalog('"Common.Cancel" = "Cancel";\n')
        target = self.target("Demo")
        source = """func label(_ value: String?) -> String {
    switch value {
    case .some(let item): return item
    case .none: return L.common.cancel
    }
}
"""
        path = target / "Demo.swift"
        path.write_text(source)
        self.run_tool("gen")
        generated = target / "Strings+Demo.swift"
        original = generated.read_text()
        self.assertIn('key: "Common.Cancel"', original)
        path.write_text(source.replace("item", "L"))
        self.run_tool("gen", "--check")
        self.run_tool("gen")
        self.assertEqual(generated.read_text(), original)

    def test_generation_checks_all_output_paths_before_writing(self):
        self.catalog('"Alpha.Title" = "One";\n"Beta.Title" = "Two";\n')
        alpha, beta = self.target("Alpha"), self.target("Beta")
        (alpha / "Alpha.swift").write_text("let title = L.alpha.title\n")
        (beta / "Beta.swift").write_text("let title = L.beta.title\n")
        first_output = alpha / "Strings+Alpha.swift"
        occupied = beta / "Strings+Beta.swift"
        occupied.mkdir()
        retained = occupied / "keep"
        retained.write_text("retained")

        for args in [("gen", "Alpha", "Beta"), ("gen", "--check", "Alpha", "Beta")]:
            with self.subTest(args=args):
                result = self.run_tool(*args, expected=1)
                self.assertIn("Strings+Beta.swift: generated output path is not a regular file", result.stderr)
                self.assertFalse(first_output.exists())
                self.assertEqual(retained.read_text(), "retained")

    def test_selective_generation_and_orphan_detection(self):
        self.catalog('"Alpha.Count_other" = "%d items";\n"Beta.Title" = "Beta";\n')
        alpha = self.target("Alpha")
        beta = self.target("Beta", loom=True)
        (alpha / "Alpha.swift").write_text("let count = L.alpha.count(2)\n")
        (beta / "Loom/view.loom").write_text('view { Text(l10n("Beta.Title")) }\n')
        self.run_tool("gen")
        first = (alpha / "Strings+Alpha.swift").read_text()
        self.assertIn("import Foundation", first)
        self.assertIn(f"zeroHolder: 0x{localization_hash('Alpha.Count_ZeroValueHolder'):016x}", first)
        self.assertIn(f"many: 0x{localization_hash('Alpha.Count_many'):016x}", first)
        self.assertFalse((beta / "Strings+Beta.swift").exists())
        untouched = (alpha / "Strings+Alpha.swift").stat().st_mtime_ns
        (beta / "Loom/view.loom").write_text('view { Text(l10n("Missing.Title")) }\n')
        result = self.run_tool("gen", "--check", expected=1)
        self.assertIn("unknown localization key 'Missing.Title'", result.stderr)
        (beta / "Loom/view.loom").write_text('view { Text(l10n("Beta.Title")) }\n')
        self.run_tool("gen", "--check")
        self.assertEqual(untouched, (alpha / "Strings+Alpha.swift").stat().st_mtime_ns)
        self.catalog('"Alpha.Count_other" = "%d items";\n"Alpha.Header" = "Header";\n"Beta.Title" = "Beta";\n')
        (alpha / "Alpha.swift").write_text("let count = L.alpha.count(2)\nlet header = L.alpha.header\n")
        self.run_tool("gen", "--check", expected=1)
        self.run_tool("gen")
        self.assertFalse((beta / "Strings+Beta.swift").exists())
        (alpha.parent.parent / "Package.swift").unlink()
        ordinary = alpha / "Strings+ManuallyWritten.swift"
        ordinary.write_text("let ordinaryConstant = 1\n")
        self.run_tool("gen", "--check", expected=1)
        self.run_tool("gen")
        self.assertFalse((alpha / "Strings+Alpha.swift").exists())
        self.assertTrue(ordinary.exists())

    def test_a_target_declared_for_two_graphs_keeps_accessors_of_both(self):
        self.catalog('"Demo.Title" = "Title";\n')
        source = self.target("Demo")
        (source / "Mac.swift").write_text("let title = L.demo.title\n")
        (source / "Shared.swift").write_text("let shared = 1\n")
        manifest = source.parent.parent / "Package.swift"
        manifest.write_text(
            'if mac { package = Package(targets: [.target(name: "Demo")]) } else {'
            ' package = Package(targets: [.target(name: "Demo", exclude: ["Mac.swift", "Strings+Demo.swift"])]) }'
        )
        self.run_tool("gen")
        self.assertIn("demo", (source / "Strings+Demo.swift").read_text())
        self.run_tool("gen", "--check")

    def test_a_conditional_target_dependency_is_not_a_target(self):
        self.catalog('"Demo.Title" = "Title";\n')
        source = self.target("Demo")
        (source.parent / "Mac.swift").write_text("let title = L.demo.title\n")
        (source.parent.parent / "ObjC").mkdir()
        (source.parent.parent / "Package.swift").write_text(
            'let package = Package(targets: [.target(name: "Helper", path: "ObjC"), .target(name: "Demo", dependencies:'
            ' [.target(name: "Helper", condition: .when(platforms: [.macOS]))], path: "Sources")])'
        )
        self.run_tool("gen")
        self.assertEqual([path.name for path in (source.parent.parent).rglob("Strings+*.swift")], ["Strings+Demo.swift"])

    def test_handwritten_strings_prefixed_source_keeps_accessor(self):
        self.catalog('"Demo.Title" = "Title";\n')
        source = self.target("Demo")
        (source / "Strings+Display.swift").write_text("let title = L.demo.title\n", encoding="utf-8")
        self.run_tool("gen")
        output = source / "Strings+Demo.swift"
        self.assertTrue(output.is_file())
        self.run_tool("gen", "--check")
        self.run_tool("gen")
        self.assertTrue(output.is_file())

    def test_swift_for_loop_keeps_the_sequence_accessor(self):
        self.catalog('"Common.Cancel" = "Cancel";\n"Common.OK" = "OK";\n')
        source = self.target("Fixture")
        (source / "Fixture.swift").write_text(
            "func render() {\n"
            "    for L in [L.common.cancel] { print(L) }\n"
            "    print(L.common.ok)\n"
            "}\n"
        )
        self.run_tool("gen")
        self.run_tool("gen", "--check")
        output = (source / "Strings+Fixture.swift").read_text()
        self.assertIn('translate(key: "Common.Cancel"', output)
        self.assertIn('translate(key: "Common.OK"', output)

    def test_swift_for_loop_keeps_local_alias_accessor(self):
        self.catalog('"Common.Cancel" = "Cancel";\n"Common.OK" = "OK";\n')
        source = self.target("Fixture")
        for value in ("L10n.self", "Localization.strings()"):
            with self.subTest(value=value):
                (source / "Fixture.swift").write_text(
                    "func render(_ models: [Model]) {\n"
                    "    for L in models.map({ item in\n"
                    f"        let L = {value}\n"
                    "        return L.commonCancel\n"
                    "    }) { print(L) }\n"
                    "    print(L.common.ok)\n"
                    "}\n"
                )
                self.run_tool("gen")
                self.run_tool("gen", "--check")
                output = (source / "Strings+Fixture.swift").read_text()
                self.assertIn('translate(key: "Common.Cancel"', output)
                self.assertIn('translate(key: "Common.OK"', output)

    def test_swift_for_loop_keeps_capture_initializer_accessor(self):
        self.catalog('"Common.Cancel" = "Cancel";\n"Common.OK" = "OK";\n')
        source = self.target("Fixture")
        for parameter in ("L", "(L: Model)", "(L: Model) -> String"):
            with self.subTest(parameter=parameter):
                (source / "Fixture.swift").write_text(
                    "struct Model { let label: String }\n"
                    "func render(_ models: [Model]) {\n"
                    "    for L in models.filter({ !$0.label.isEmpty }).map({\n"
                    f"        [labels = models.map {{ {parameter} in L.common.cancel }}]\n"
                    "        item in labels + [item.label]\n"
                    "    }) { print(L) }\n"
                    "    print(L.common.ok)\n"
                    "}\n"
                )
                self.run_tool("gen")
                self.run_tool("gen", "--check")
                output = (source / "Strings+Fixture.swift").read_text()
                self.assertIn('translate(key: "Common.Cancel"', output)
                self.assertIn('translate(key: "Common.OK"', output)

    def test_swift_for_loop_keeps_accessors_in_following_closure_and_if(self):
        self.catalog('"Common.Cancel" = "Cancel";\n"Common.OK" = "OK";\n')
        source = self.target("Fixture")
        for call in ("()", ".self()", "\n        .self()"):
            with self.subTest(call=call):
                (source / "Fixture.swift").write_text(
                    "struct Model { let label: String }\n"
                    "func render(_ models: [Model]) {\n"
                    "    for L in models where L.label.count > 0 { print(L.label.count) }\n"
                    "    { print(L.common.cancel) }" + call + "\n"
                    "    if true { print(L.common.ok) }\n"
                    "}\n"
                )
                self.run_tool("gen")
                self.run_tool("gen", "--check")
                output = (source / "Strings+Fixture.swift").read_text()
                self.assertIn('translate(key: "Common.Cancel"', output)
                self.assertIn('translate(key: "Common.OK"', output)

    def test_mixed_target_generates_only_typed_accessors(self):
        self.catalog(
            '"Both.Header" = "Header";\n'
            '"Only.Loom_other" = "%d Loom rows";\n'
            '"Only.Lookup" = "Lookup";\n'
            '"Only.Swift" = "Swift";\n'
        )
        source = self.target("Example", loom=True)
        (source / "Example.swift").write_text(
            'let header = L.both.header\n'
            'let swift = L.only.swift\n'
            'let lookup = translate(key: "Only.Lookup", [])\n'
        )
        (source / "Loom/view.loom").write_text(
            'view { Text(l10n("Both.Header")); Text(l10nPlural("Only.Loom", 2)) }\n'
        )
        self.run_tool("gen")
        output = (source / "Strings+Example.swift").read_text()
        self.assertIn('translate(key: "Both.Header"', output)
        self.assertIn('translate(key: "Only.Swift"', output)
        self.assertNotIn('"Only.Loom_other"', output)
        self.assertNotIn('"Only.Lookup"', output)
        self.run_tool("gen", "--check")
        self.assertIn("0 English keys without", self.run_tool("lint").stdout)

    def test_loom_metadata_keys_count_as_used(self):
        self.catalog('"Example.Cancel" = "Cancel";\n"Example.Subtitle" = "Subtitle";\n')
        source = self.target("Example", loom=True)
        view = source / "Loom/view.loom"
        view.write_text('meta cancelButton = "Example.Cancel"\nmeta subtitle = "Example.Subtitle"\n')
        self.assertIn("0 English keys without", self.run_tool("lint").stdout)
        view.write_text('meta cancelButton = "Example.Missing"\n')
        result = self.run_tool("gen", "--check", expected=1)
        self.assertIn("unknown localization key 'Example.Missing'", result.stderr)

    def test_package_selectors_use_portable_paths(self):
        self.catalog('"Example.Title" = "Title";\n')
        source = self.target("Example")
        (source / "Title.swift").write_text("let title = L.example.title\n")
        self.assertIn("packages/Example:Example\tpackages/Example/", self.run_tool("list").stdout)
        self.run_tool("gen", "packages/Example:Example")
        self.run_tool("gen", "packages/Example", "--check")
        self.run_tool("gen", str(Path("packages/Example")), "--check")

    def test_crlf_accessors_can_be_updated_but_ordinary_sources_are_preserved(self):
        self.catalog('"Example.Title" = "Title";\n')
        source = self.target("Example")
        (source / "Title.swift").write_text("let title = L.example.title\n")
        self.run_tool("gen")
        output = source / "Strings+Example.swift"
        original = output.read_bytes()
        output.write_bytes(original.replace(b"\n", b"\r\n"))
        self.run_tool("gen", "--check")
        self.catalog('"Example.Title" = "Hello %@";\n')
        (source / "Title.swift").write_text('let title = L.example.title("Bob")\n')
        self.run_tool("gen", "--check", expected=1)
        self.run_tool("gen")
        self.assertNotEqual(output.read_bytes(), original)
        ordinary = b"import Foundation\r\n\r\nenum L {\r\n}\r\n"
        output.write_bytes(ordinary)
        self.assertIn("ordinary source", self.run_tool("gen", expected=1).stderr)
        self.assertEqual(output.read_bytes(), ordinary)

    def test_generated_file_check_accepts_renderer_output(self):
        self.catalog(
            '"Profile.Count_other" = "%d items";\n'
            '// l10n-params: from, to\n"Profile.Move" = "%@ to %f";\n'
            '"Type.default" = "Default";\n'
            '"Menu.Café" = "Café";\n'
        )
        entries = Catalog.load(self.catalog_path).entries.values()
        for import_runtime in (True, False):
            self.assertTrue(is_generated(render(entries, import_runtime=import_runtime).encode()))

    def test_generation_preserves_handwritten_code_in_accessor_files(self):
        self.catalog('"Example.Title" = "Title";\n')
        source = self.target("Example")
        view = source / "Title.swift"
        view.write_text("let title = L.example.title\n")
        self.run_tool("gen")
        output = source / "Strings+Example.swift"
        generated = output.read_bytes()
        edits = {
            "extension": generated + b"\nextension L.example { static var badge: String { title.uppercased() } }\n",
            "member": generated.replace(b"    }\n", b"        static let fallback = 1\n    }\n"),
            "expression": generated.replace(b") }\n", b").uppercased() }\n"),
        }
        for name, mixed in edits.items():
            with self.subTest(edit=name):
                output.write_bytes(mixed)
                self.assertIn("ordinary source", self.run_tool("gen", expected=1).stderr)
                self.assertEqual(output.read_bytes(), mixed)
        output.write_bytes(edits["extension"])
        view.write_text("let title = strings().exampleTitle\n")
        self.run_tool("migrate", "Example", expected=1)
        self.assertEqual(view.read_text(), "let title = strings().exampleTitle\n")
        view.write_text("")
        self.run_tool("gen", expected=1)
        self.assertEqual(output.read_bytes(), edits["extension"])

    def test_orphan_cleanup_keeps_mixed_files(self):
        self.catalog('"Example.Title" = "Title";\n')
        source = self.target("Example")
        (source / "Title.swift").write_text("let title = L.example.title\n")
        self.run_tool("gen")
        output = source / "Strings+Example.swift"
        mixed = output.read_bytes() + b"let customTitle = L.example.title\n"
        output.write_bytes(mixed)
        inventory = source / "Strings+Old.swift"
        old = b'private let generatedLoomLocalizationKeys = [\n    "Example.Title",\n]\nlet custom = 1\n'
        inventory.write_bytes(old)
        (source.parent.parent / "Package.swift").unlink()
        self.run_tool("gen")
        self.assertEqual(output.read_bytes(), mixed)
        self.assertEqual(inventory.read_bytes(), old)

    def test_generation_removes_old_loom_key_inventory(self):
        self.catalog('"Example.Title" = "Title";\n')
        source = self.target("Example", loom=True)
        (source / "Loom/view.loom").write_text('view { Text(l10n("Example.Title")) }\n')
        output = source / "Strings+Example.swift"
        output.write_bytes(b'private let generatedLoomLocalizationKeys = [\r\n    "Example.Title",\r\n]\r\n')
        self.run_tool("gen", "Example", "--check", expected=1)
        self.run_tool("gen", "Example")
        self.assertFalse(output.exists())
        self.run_tool("gen", "--check")

    def test_migration_preserves_sources_shared_with_other_targets(self):
        self.catalog('"Common.Title" = "Title";\n')
        main = self.target("Main")
        share = self.target("Share")
        shared = main / "View.swift"
        shared.write_text("let title = strings().commonTitle\n")
        link = share / "SharedView.swift"
        try:
            link.symlink_to(shared)
        except OSError as error:
            self.skipTest(f"symlinks are unavailable: {error}")
        self.run_tool("migrate", "Share")
        self.assertTrue(link.is_symlink())
        self.assertEqual(shared.read_text(), "let title = L.common.title\n")
        self.assertTrue((main / "Strings+Main.swift").is_file())
        self.assertTrue((share / "Strings+Share.swift").is_file())
        self.run_tool("gen", "--check")

    def checkout_link(self, path, destination):
        def git(*args, data=None):
            return subprocess.check_output(["git", "-c", "core.symlinks=false", *args], cwd=self.root, input=data)

        git("init", "-q")
        blob = git("hash-object", "-w", "--stdin", data=destination.encode()).decode().strip()
        relative = path.relative_to(self.root).as_posix()
        git("update-index", "--add", "--cacheinfo", "120000", blob, relative)
        git("checkout-index", "--", relative)
        self.assertFalse(path.is_symlink())

    def test_migration_with_text_links_updates_the_source_and_both_owners(self):
        self.catalog('"Common.Title" = "Title";\n')
        main = self.target("Main")
        share = self.target("Share")
        source = main / "View.swift"
        link = share / "SharedView.swift"
        destination = "../../../Main/Sources/Main/View.swift"
        self.checkout_link(link, destination)
        for owner in ("Share", "Main"):
            with self.subTest(owner=owner):
                source.write_text("let title = strings().commonTitle\n")
                output = main / "Strings+Main.swift"
                other = share / "Strings+Share.swift"
                output.unlink(missing_ok=True)
                other.unlink(missing_ok=True)
                self.run_tool("migrate", owner)
                self.assertEqual(source.read_text(), "let title = L.common.title\n")
                self.assertEqual(link.read_text(), destination)
                self.assertTrue(output.is_file())
                self.assertTrue(other.is_file())
                self.run_tool("gen", "--check")

    def test_pre_commit_reads_linked_sources_from_the_index(self):
        self.catalog('"Common.Title" = "Title";\n')
        main = self.target("Main")
        share = self.target("Share")
        source = main / "View.swift"
        source.write_text("let title = L.common.title\n")
        self.checkout_link(share / "SharedView.swift", "../../../Main/Sources/Main/View.swift")
        self.run_tool("gen")
        hooks = self.root / ".githooks"
        hooks.mkdir()
        shutil.copy2(TOOLS.parent / ".githooks/pre-commit", hooks)
        git = ["git", "-c", "core.symlinks=false", "-c", "core.hooksPath=.githooks"]
        subprocess.run([*git, "add", "--", "."], cwd=self.root, check=True, capture_output=True)
        source.write_text("let title = 0\n")
        command = [*git, "hook", "run", "pre-commit"]
        result = subprocess.run(command, cwd=self.root, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        subprocess.run([*git, "add", "--", str(source)], cwd=self.root, check=True)
        result = subprocess.run(command, cwd=self.root, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Strings+Main.swift: generated output is stale", result.stderr)
        self.assertIn("Strings+Share.swift: generated output is stale", result.stderr)

    def test_unresolved_text_link_preserves_generated_output(self):
        self.catalog('"Common.Title" = "Title";\n')
        share = self.target("Share")
        source = share / "View.swift"
        source.write_text("let title = L.common.title\n")
        self.run_tool("gen")
        output = share / "Strings+Share.swift"
        original = output.read_bytes()
        source.unlink()
        self.checkout_link(share / "SharedView.swift", "Missing.swift")
        result = self.run_tool("gen", expected=1)
        self.assertIn("SharedView.swift", result.stderr)
        self.assertEqual(output.read_bytes(), original)

    def test_text_link_to_a_submodule_is_read_only_when_present(self):
        self.catalog('"Common.Title" = "Title";\n')
        owner = self.target("Main")
        link = owner / "SharedView.swift"
        self.checkout_link(link, "../../../../submodules/Shared/View.swift")
        self.run_tool("gen", "--check")
        source = self.root / "submodules/Shared/View.swift"
        source.parent.mkdir(parents=True)
        source.write_text("let title = strings().commonTitle\n")
        self.run_tool("gen")
        self.assertTrue((owner / "Strings+Main.swift").is_file())
        result = self.run_tool("migrate", "Main", expected=1)
        self.assertIn("submodule", result.stderr)
        self.assertEqual(source.read_text(), "let title = strings().commonTitle\n")

    def test_missing_loom_key_in_multiline_plural_choice(self):
        self.catalog('"Items.Channel_other" = "%d items";\n')
        source = self.target("Example", loom=True)
        (source / "Loom/view.loom").write_text(
            'let key = peer?.broadcast == true ? "Items.Channel"\n'
            '    : "Items.Group"\n'
            'Text(l10nPlural(key, count))\n'
        )
        result = self.run_tool("gen", "--check", expected=1)
        self.assertIn("Loom/view.loom:2: unknown localization key 'Items.Group_other'", result.stderr)

    def test_diagnostics_name_the_source_line_and_locale(self):
        self.catalog('"ShareExtension.Label" = "%@";\n')
        source = self.target("Example", loom=True)
        loom = source / "Loom/view.loom"
        loom.write_text('\nview { Text(l10n("Typo.Label")) }\n')
        result = self.run_tool("gen", "--check", expected=1)
        self.assertIn("Loom/view.loom:2: unknown localization key 'Typo.Label'", result.stderr)
        loom.unlink()
        localized = self.root / "TelegramShare/de.lproj/Localizable.strings"
        localized.parent.mkdir(parents=True)
        localized.write_text('"ShareExtension.Label" = "%d";\n', encoding="utf-16")
        result = self.run_tool("gen", "--check", "--check-translations", expected=1)
        self.assertIn("TelegramShare/de.lproj/Localizable.strings:1: ShareExtension.Label: placeholder types", result.stderr)

    def test_grandfathered_placeholder_layouts_apply_to_translations(self):
        self.catalog(
            '"Premium.Boarding.FileSize.Info" = "%2$@ per each document";\n'
            '"TranslateModal.StyleByAuthor" = "Style by [@%1$@](https://t.me/%1$@)";\n'
        )
        localized = self.root / "Telegram-Mac/de.lproj/Localizable.strings"
        localized.parent.mkdir(parents=True)
        localized.write_text(
            '"Premium.Boarding.FileSize.Info" = "%2$@ pro Dokument";\n'
            '"TranslateModal.StyleByAuthor" = "Stil von [@%1$@](https://t.me/%1$@)";\n',
            encoding="utf-16",
        )
        self.run_tool("gen", "--check", "--check-translations")
        self.catalog('"Plugins.Example" = "%1$@";\n')
        localized.write_text('"Plugins.Example" = "%2$@";\n', encoding="utf-16")
        result = self.run_tool("gen", "--check", "--check-translations", expected=1)
        self.assertIn("placeholder indices must start at 1 and be consecutive", result.stderr)
        self.catalog('"Premium.Boarding.FileSize.Info" = "%2$@";\n')
        localized.write_text('"Premium.Boarding.FileSize.Info" = "%2$d";\n', encoding="utf-16")
        result = self.run_tool("gen", "--check", "--check-translations", expected=1)
        self.assertIn("placeholder types are ('Int',), expected ('String',)", result.stderr)


if __name__ == "__main__":
    unittest.main()
