import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import share_assets


class ShareAssetsTests(unittest.TestCase):
    def test_same_tree_rejects_file_directory_mismatch(self):
        with tempfile.TemporaryDirectory() as folder:
            left = Path(folder) / "left"
            right = Path(folder) / "right"
            left.mkdir()
            right.mkdir()
            (left / "icon.png").write_bytes(b"png")
            (right / "icon.png").mkdir()
            self.assertFalse(share_assets.same_tree(left, right))
            self.assertFalse(share_assets.same_tree(right, left))

            same = Path(folder) / "same"
            same.mkdir()
            (same / "icon.png").write_bytes(b"png")
            self.assertTrue(share_assets.same_tree(left, same))

    def test_vector_lookup_accepts_swift_whitespace(self):
        for snippet in (
            'shareNamedImage("Icon_Topic_General")',
            'shareNamedImage( "Icon_Topic_General")',
            'shareNamedImage(\n    "Icon_Topic_General"\n)',
            'TelegramVectorIcons.image(named:"Icon_Topic_General")',
        ):
            with self.subTest(snippet=snippet):
                with patch.object(share_assets, "asset_sets", return_value={}), \
                        patch.object(share_assets, "theme_image_mapping", return_value={}), \
                        patch.object(share_assets, "appearance_mapping", return_value=({}, set())), \
                        patch.object(share_assets, "share_target_sources", return_value=["fake.swift"]), \
                        patch.object(share_assets, "package_sources", return_value=[]), \
                        patch.object(share_assets.os, "listdir", return_value=["Icon_Topic_General.svg"]), \
                        patch.object(share_assets.os.path, "isdir", return_value=True), \
                        patch.object(share_assets, "read", return_value=snippet):
                    share_assets.collect()

        with patch.object(share_assets, "asset_sets", return_value={}), \
                patch.object(share_assets, "theme_image_mapping", return_value={}), \
                patch.object(share_assets, "appearance_mapping", return_value=({}, set())), \
                patch.object(share_assets, "share_target_sources", return_value=["fake.swift"]), \
                patch.object(share_assets, "package_sources", return_value=[]), \
                patch.object(share_assets.os, "listdir", return_value=["Icon_Topic_General.svg"]), \
                patch.object(share_assets.os.path, "isdir", return_value=True), \
                patch.object(share_assets, "read", return_value='NSImage(named: "Icon_Topic_General")'):
            with self.assertRaisesRegex(SystemExit, "Icon_Topic_General"):
                share_assets.collect()

    def test_conditional_theme_image_arguments(self):
        expr = "themeImage(mark == .incorrect ? .iconPollSelectedIncorrect : .iconPollSelected)"
        self.assertEqual(
            share_assets.extract_theme_images(expr),
            ["iconPollSelectedIncorrect", "iconPollSelected"],
        )
        self.assertEqual(share_assets.extract_theme_images("themeImage(.direct)"), ["direct"])

    def test_local_recipe_function_images(self):
        appearance = """
private let themeIconRecipes: [IconRecipe] = {
    func verifyRecipe(active: Bool) -> IconRecipe {
        .custom {
            themeImage(.iconVerifyDialog)
        }
    }
    let custom: [Key: IconRecipe] = [
        .verifyDialog: verifyRecipe(active: false), .verifyDialogActive: verifyRecipe(active: true),
    ]
    return []
}()
"""
        icons = """
public enum Key: Int, CaseIterable {
    case verifyDialog, verifyDialogActive
    }
"""
        def fake_read(path):
            return icons if path == share_assets.ICONS_THEME else appearance

        with patch.object(share_assets, "read", side_effect=fake_read):
            mapping, _ = share_assets.appearance_mapping({"iconVerifyDialog": "iconVerifyDialog"})
        self.assertEqual(mapping["verifyDialog"], ["iconVerifyDialog"])
        self.assertEqual(mapping["verifyDialogActive"], ["iconVerifyDialog"])


if __name__ == "__main__":
    unittest.main()
