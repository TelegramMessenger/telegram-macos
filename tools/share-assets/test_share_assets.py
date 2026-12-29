import os
import shutil
import subprocess
import sys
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



class CatalogSyncTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.tool = self.root / "tools/share-assets/share_assets.py"
        self.tool.parent.mkdir(parents=True)
        shutil.copyfile(share_assets.__file__, self.tool)
        shutil.copyfile(Path(share_assets.__file__).resolve().parents[1] / "checkout_links.py",
                        self.root / "tools/checkout_links.py")
        self.main = self.root / "Telegram-Mac/Assets.xcassets"
        self.catalog = self.root / "TelegramShare/Assets.xcassets"
        self.theme = self.root / "TelegramShare/ShareThemeImages.swift"
        self.test = self.root / "packages/TelegramTheme/Tests/TelegramThemeShareTests/ShareThemeAssets.swift"
        self.put("Telegram-Mac/Assets.xcassets/Contents.json", "{}\n")
        for name in ("A", "B"):
            self.put(f"Telegram-Mac/Assets.xcassets/{name}.imageset/Contents.json", "{}\n")
            self.put(f"Telegram-Mac/Assets.xcassets/{name}.imageset/picture.png", "bytes-" + name)
        self.put("packages/TelegramTheme/Sources/TelegramTheme/TelegramThemeHooks.swift",
                 'public enum TelegramThemeImage: String {\n    case icon = "A"\n}\n')
        self.put("packages/TelegramTheme/Sources/TelegramTheme/Appearance.swift", "themeImage(.icon)\n")
        self.put("packages/TelegramIconsTheme/Sources/TelegramIconsTheme.swift",
                 "public enum Key: Int, CaseIterable {\n        case icon\n    }\n")
        self.put("Telegram.xcodeproj/project.pbxproj",
                 "C232EA8D1E1D07E700C4D38C /* Sources */ = { files = ( /* Share.swift in Sources */ ); };\n")
        self.put("TelegramShare/Share.swift", 'let name = "B"\n')

    def put(self, path, text):
        destination = self.root / path
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(text, encoding="utf-8")
        return destination

    def snapshot(self, catalog=None):
        target = self.catalog if catalog is None else catalog
        return {str(path.relative_to(target)): path.read_bytes()
                for path in target.rglob("*") if path.is_file()}

    def generated(self):
        return self.theme.read_bytes(), self.test.read_bytes()

    def leftovers(self):
        return list(self.catalog.parent.glob("." + self.catalog.name + ".sync-*"))

    def run_cli(self, command, wrapper=None):
        return subprocess.run([sys.executable, "-B", str(wrapper or self.tool), command],
                              cwd=self.root, capture_output=True, text=True, timeout=10)

    def sync_good(self):
        result = self.run_cli("sync")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        result = self.run_cli("check")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return self.snapshot(), self.generated()

    def fault_wrapper(self, mode):
        code = """
import os
from pathlib import Path
import share_assets

rename = os.rename
target = Path(share_assets.SHARE_CATALOG)
mode = %r
into_target = 0

def fail_publish(source, destination):
    global into_target
    if mode == "first" and Path(source) == target:
        raise OSError("injected first rename failure")
    if Path(destination) == target:
        into_target += 1
        if into_target == 1 or mode == "rollback":
            raise OSError("injected replacement or rollback failure")
    return rename(source, destination)

os.rename = fail_publish
share_assets.main()
""" % mode
        return self.put("tools/share-assets/injected.py", code)

    def test_first_sync_and_successful_replacement(self):
        self.assertFalse(self.catalog.exists())
        old, generated = self.sync_good()
        old_mode = self.catalog.stat().st_mode & 0o777
        self.assertEqual(len(old), 5)
        self.put("Telegram-Mac/Assets.xcassets/A.imageset/picture.png", "changed-A")
        self.put("TelegramShare/Share.swift", 'let name = "unreferenced"\n')
        new, _ = self.sync_good()
        self.assertEqual(new["A.imageset/picture.png"], b"changed-A")
        self.assertFalse(any(name.startswith("B.imageset/") for name in new))
        self.assertEqual(len(new), 3)
        self.assertEqual(self.catalog.stat().st_mode & 0o777, old_mode)
        self.assertEqual(self.leftovers(), [])

    def test_missing_source_contents_does_not_destroy_existing_catalog(self):
        old, generated = self.sync_good()
        (self.main / "Contents.json").unlink()
        result = self.run_cli("sync")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.snapshot(), old)
        self.assertEqual(self.generated(), generated)
        self.assertEqual(self.leftovers(), [])

    def test_broken_source_asset_keeps_existing_catalog_and_generated_files(self):
        old, generated = self.sync_good()
        source = self.main / "B.imageset"
        source.rename(self.root / "held-B")
        try:
            source.symlink_to(self.root / "missing", target_is_directory=True)
        except (OSError, NotImplementedError):
            self.skipTest("directory symlinks unavailable")
        result = self.run_cli("sync")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.snapshot(), old)
        self.assertEqual(self.generated(), generated)
        self.assertEqual(self.leftovers(), [])

    def test_failed_first_sync_does_not_create_incomplete_catalog(self):
        (self.main / "Contents.json").unlink()
        result = self.run_cli("sync")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.catalog.exists())
        self.assertFalse(self.theme.exists())
        self.assertFalse(self.test.exists())
        self.assertEqual(self.leftovers(), [])

    def test_first_rename_failure_keeps_existing_catalog(self):
        old, generated = self.sync_good()
        self.put("Telegram-Mac/Assets.xcassets/A.imageset/picture.png", "changed-A")
        result = self.run_cli("sync", self.fault_wrapper("first"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("injected first rename failure", result.stderr)
        self.assertEqual(self.snapshot(), old)
        self.assertEqual(self.generated(), generated)
        self.assertEqual(self.leftovers(), [])

    def test_publication_failure_restores_old_catalog(self):
        old, generated = self.sync_good()
        self.put("Telegram-Mac/Assets.xcassets/A.imageset/picture.png", "changed-A")
        result = self.run_cli("sync", self.fault_wrapper("publish"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("injected replacement", result.stderr)
        self.assertEqual(self.snapshot(), old)
        self.assertEqual(self.generated(), generated)
        self.assertEqual(self.leftovers(), [])
        new, _ = self.sync_good()
        self.assertEqual(new["A.imageset/picture.png"], b"changed-A")

    def test_rollback_failure_preserves_previous_catalog_for_recovery(self):
        old, generated = self.sync_good()
        self.put("Telegram-Mac/Assets.xcassets/A.imageset/picture.png", "changed-A")
        result = self.run_cli("sync", self.fault_wrapper("rollback"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("previous catalog kept at", result.stderr)
        self.assertFalse(self.catalog.exists())
        self.assertEqual(self.generated(), generated)
        leftovers = self.leftovers()
        self.assertEqual(len(leftovers), 1)
        backup = leftovers[0] / "previous"
        self.assertIn(str(backup), result.stderr)
        self.assertEqual(self.snapshot(backup), old)

    def test_backup_cleanup_failure_warns_without_undoing_published_catalog(self):
        old, generated = self.sync_good()
        self.put("Telegram-Mac/Assets.xcassets/A.imageset/picture.png", "changed-A")
        self.put("packages/TelegramTheme/Sources/TelegramTheme/TelegramThemeHooks.swift",
                 'public enum TelegramThemeImage: String {\n    case icon = "A"\n    case second = "B"\n}\n')
        self.put("packages/TelegramTheme/Sources/TelegramTheme/Appearance.swift",
                 "themeImage(.icon)\nthemeImage(.second)\n")
        wrapper = self.put("tools/share-assets/cleanup_failure.py", """
from pathlib import Path
import shutil
import share_assets

remove_tree = shutil.rmtree

def fail_cleanup(path, *args, **kwargs):
    if Path(path).name == "previous":
        raise PermissionError("injected cleanup failure")
    return remove_tree(path, *args, **kwargs)

shutil.rmtree = fail_cleanup
share_assets.main()
""")
        result = self.run_cli("sync", wrapper)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("old share catalog cleanup incomplete", result.stderr)
        self.assertEqual(self.snapshot()["A.imageset/picture.png"], b"changed-A")
        self.assertNotEqual(self.generated(), generated)
        check = self.run_cli("check")
        self.assertEqual(check.returncode, 0, check.stdout + check.stderr)
        leftovers = self.leftovers()
        self.assertEqual(len(leftovers), 1)
        self.assertEqual(self.snapshot(leftovers[0] / "previous"), old)

    def test_broken_catalog_target_symlink_is_not_moved(self):
        try:
            self.catalog.symlink_to(self.root / "missing", target_is_directory=True)
        except (OSError, NotImplementedError):
            self.skipTest("directory symlinks unavailable")
        result = self.run_cli("sync")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.catalog.is_symlink())
        self.assertFalse(self.catalog.exists())
        self.assertFalse(self.theme.exists())
        self.assertFalse(self.test.exists())
        self.assertEqual(self.leftovers(), [])


    def test_catalog_target_symlink_is_not_moved_or_modified(self):
        old, generated = self.sync_good()
        held = self.root / "held-catalog"
        self.catalog.rename(held)
        try:
            self.catalog.symlink_to(held, target_is_directory=True)
        except (OSError, NotImplementedError):
            self.skipTest("directory symlinks unavailable")
        result = self.run_cli("sync")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.catalog.is_symlink())
        self.assertEqual(self.snapshot(held), old)
        self.assertEqual(self.generated(), generated)
        self.assertEqual(self.leftovers(), [])


if __name__ == "__main__":
    unittest.main()
