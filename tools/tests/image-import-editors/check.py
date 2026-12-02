from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[3]


class IsolatedEditorImports(unittest.TestCase):
    def source(self, path):
        return (ROOT / path).read_text()

    def assert_isolated(self, path):
        source = self.source(path)
        self.assertIsNone(re.search(r'NSImage\((?:contentsOf|contentsOfFile|data|pasteboard)\s*:', source), path)
        self.assertIsNone(re.search(r'readObjects\s*\(\s*forClasses:\s*\[\s*NSImage\.self', source), path)
        self.assertIsNone(re.search(r'CGImageSource(?:CreateWithURL|CreateWithData|CreateImageAtIndex|CreateThumbnailAtIndex|CopyPropertiesAtIndex)\(', source), path)

    def test_chat_and_avatar_pasteboard_parser(self):
        self.assert_isolated('packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift')

    def test_local_import_helpers_never_parse_encoded_bytes(self):
        self.assert_isolated('packages/ImageDecodeXPC/Sources/ImageDecodeXPC/LocalImageImport.swift')

    def test_canvas_paste(self):
        self.assert_isolated('packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasController.swift')

    def test_canvas_drop(self):
        self.assert_isolated('packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasView.swift')

    def test_avatar_import(self):
        self.assert_isolated('packages/AvatarEditorUI/Sources/AvatarEditorUI/EditImageModalController.swift')
        self.assert_isolated('packages/AvatarEditorUI/Sources/AvatarEditorUI/EditImageLoomLibrary.swift')

    def test_chat_wallpaper(self):
        self.assert_isolated('packages/WallpaperUI/Sources/WallpaperUI/ChatWallpaperModalController.swift')

    def test_channel_wallpaper(self):
        self.assert_isolated('packages/WallpaperUI/Sources/WallpaperUI/ChannelWallpapersController.swift')

    def test_story_pixels(self):
        self.assert_isolated('packages/StoriesUI/Sources/StoriesUI/StoryCreationRendering.swift')

    def test_story_location(self):
        self.assert_isolated('packages/StoriesUI/Sources/StoriesUI/StoryCreationSourceLocation.swift')

    def test_peer_avatar_picker(self):
        self.assert_isolated('Telegram-Mac/packages-integration/hooks/ChatUIHooksInstall.swift')

    def test_sticker_import(self):
        self.assert_isolated('Telegram-Mac/packages-integration/hooks/EntertainmentUIHooksInstall.swift')

    def test_wallpaper_imports_cancel_on_disappear(self):
        for name in ['ChatWallpaperModalController', 'ChannelWallpapersController']:
            source = self.source(f'packages/WallpaperUI/Sources/WallpaperUI/{name}.swift')
            self.assertIn('controller.willDisappear = { _ in\n        importDisposable.set(nil)\n    }', source)

    def test_story_dependency(self):
        self.assertIn('("ImageDecodeXPC", "../ImageDecodeXPC")', self.source('packages/StoriesUI/Package.swift'))


if __name__ == '__main__':
    unittest.main()
