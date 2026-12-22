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
from l10n_generate import localization_hash


class LocalizationGeneratorTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "tools").mkdir()
        for name in ("l10n", "l10n_catalog.py", "l10n_generate.py", "l10n_source.py"):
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

    def test_last_catalog_entry_and_named_positional_arguments(self):
        self.catalog('"Chat.Invoice" = "%@";\n// l10n-params: sender, amount\n"Chat.Invoice" = "%2$d from %1$@";\n')
        catalog = Catalog.load(self.catalog_path)
        entry = catalog.entries["Chat.Invoice"]
        self.assertEqual(entry.typed, "chat.invoice")
        self.assertEqual([(param.label, param.type) for param in entry.params], [("sender", "String"), ("amount", "Int")])
        self.catalog_path.write_text('"Chat.Invoice" = "%@";', encoding="utf-8")
        with self.assertRaisesRegex(CatalogError, "UTF-16"):
            Catalog.load(self.catalog_path)

    def test_unsafe_placeholder_layouts_are_diagnosed(self):
        for value in ("%2$@", "%1$@ + %1$@", "%1$@ %1$d", "%.2f", "%$@", "%1$d %@"):
            with self.subTest(value=value):
                self.assertTrue(parameter_types(value)[1])
        self.assertEqual(parameter_types("100% complete and %2$d for %1$@"), (("String", "Int"), []))
        self.assertEqual(parameter_types("%2$@", compatibility_key="Premium.Boarding.FileSize.Info"), (("String",), []))
        self.assertTrue(parameter_types("%2$d", compatibility_key="Premium.Boarding.FileSize.Info")[1])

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

    def test_generation_removes_old_loom_key_inventory(self):
        self.catalog('"Example.Title" = "Title";\n')
        source = self.target("Example", loom=True)
        (source / "Loom/view.loom").write_text('view { Text(l10n("Example.Title")) }\n')
        output = source / "Strings+Example.swift"
        output.write_text('private let generatedLoomLocalizationKeys = [\n    "Example.Title",\n]\n')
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
            if getattr(error, "winerror", None) == 1314:
                self.skipTest("creating symlinks requires privileges on Windows")
            raise
        self.run_tool("migrate", "Share")
        self.assertTrue(link.is_symlink())
        self.assertEqual(shared.read_text(), "let title = L.common.title\n")
        self.assertTrue((main / "Strings+Main.swift").is_file())
        self.assertTrue((share / "Strings+Share.swift").is_file())
        self.run_tool("gen", "--check")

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

    def test_crlf_generated_outputs_and_posix_selectors(self):
        self.catalog('"Example.Title" = "Title";\n"Example.Subtitle" = "Subtitle";\n')
        source = self.target("Example", loom=True)
        (source / "Example.swift").write_text("let title = L.example.title\n")
        self.run_tool("gen", "packages/Example")
        output = source / "Strings+Example.swift"
        output.write_bytes(output.read_bytes().replace(b"\n", b"\r\n"))
        self.run_tool("gen", "packages/Example:Example", "--check")
        self.run_tool("gen", r"packages\Example", "--check")
        listed = self.run_tool("list").stdout
        self.assertIn("packages/Example:Example\tpackages/Example/Sources/Example/Strings+Example.swift", listed)
        (source / "Example.swift").write_text("let title = L.example.title\nlet subtitle = L.example.subtitle\n")
        stale = self.run_tool("gen", "packages/Example", "--check", expected=1)
        self.assertIn("packages/Example/Sources/Example/Strings+Example.swift: generated output is stale", stale.stderr)
        self.run_tool("gen", "packages/Example")
        self.assertNotIn(b"\r\n", output.read_bytes())
        output.write_bytes(b'private let generatedLoomLocalizationKeys = [\r\n    "Example.Title",\r\n]\r\n')
        (source / "Example.swift").write_text("")
        (source / "Loom/view.loom").write_text('view { Text(l10n("Example.Title")) }\n')
        self.run_tool("gen", "packages/Example")
        self.assertFalse(output.exists())


if __name__ == "__main__":
    unittest.main()
