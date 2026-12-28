import sys
import unittest
from pathlib import Path
from unittest.mock import Mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import l10n_catalog


class L10nCatalogTests(unittest.TestCase):
    def test_bare_catalog_rejects_missing_utf16_bom(self):
        path = Mock(**{"read_bytes.return_value": 'A="x";'.encode("utf-16")[2:]})
        with self.assertRaisesRegex(l10n_catalog.CatalogError, "expected a UTF-16 localization catalog with a BOM"):
            l10n_catalog.read_catalog(path, bare_keys=True)

    def test_bare_catalog_cr_comment_preserves_next_entry(self):
        path = Mock(**{"read_bytes.return_value": '// note\rA="x";'.encode("utf-16")})
        entries = l10n_catalog.read_catalog(path, bare_keys=True)
        self.assertEqual(list(entries), ["A"])
        self.assertEqual(entries["A"].line, 2)

    def test_rejects_single_underscore_accessor(self):
        raw = l10n_catalog.RawEntry("A.B", "x", 1, {"accessor": "_"})
        with self.assertRaisesRegex(l10n_catalog.CatalogError, "invalid Swift accessor name"):
            l10n_catalog.make_entry(raw)


if __name__ == "__main__":
    unittest.main()
