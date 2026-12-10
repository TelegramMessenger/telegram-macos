from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[4]

class RoutingTests(unittest.TestCase):
    def test_external_rich_text_is_imported_asynchronously(self):
        expected = {
            'packages/ChatUI/Sources/ChatUI/ChatInputView.swift': 'InputPasteboardParser.attributedText(pasteboard)',
            'packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderLoomLibrary.swift': 'PreviewSenderChatHooks.shared.pasteboardAttributedText(pasteboard)',
            'packages/StoriesUI/Sources/StoriesUI/StoryInputComposer.swift': 'StoriesHooks.shared.pasteboardAttributedText(pasteboard)',
        }
        for path, call in expected.items():
            with self.subTest(path=path):
                source = (ROOT / path).read_text()
                self.assertNotIn('NSAttributedString(data:', source)
                self.assertIn(call, source)
                self.assertIn('richTextImportDisposable.dispose()', source)
        self.assertIn('InputPasteboardParser.attributedText(pasteboard)', (ROOT / 'Telegram-Mac/packages-integration/hooks/StoriesHooksInstall.swift').read_text())
        self.assertIn('InputPasteboardParser.attributedText(pasteboard)', (ROOT / 'Telegram-Mac/packages-integration/hooks/PreviewSenderUIHooksInstall.swift').read_text())

    def test_paste_import_requires_strict_schema(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift').read_text()
        self.assertIn('DocumentClient.fast.importSanitizedText', source)
        self.assertIn('.rtfd', source)
        self.assertNotIn('DispatchSemaphore', source)

    def test_text_view_intercepts_rich_drop_before_appkit(self):
        source = (ROOT / 'packages/InputView/Sources/InputView/ChatInputTextView.swift').read_text()
        read = source.split('public override func readSelection(', 1)[1].split('@objc override public func copy(', 1)[0]
        paste = source.split('@objc override public func paste(', 1)[1].split('public override func becomeFirstResponder(', 1)[0]
        self.assertIn('processExternalRichText(pboard)', read)
        self.assertIn('processExternalRichText(NSPasteboard.general)', paste)

    def test_native_markdown_is_imported_asynchronously(self):
        source = (ROOT / 'packages/InstantPageRendering/Sources/InstantPageRendering/MarkdownInstantPage.swift').read_text()
        self.assertNotIn('NSAttributedString(markdown:', source)
        self.assertNotIn('markdown: Data(preparedSource.text.utf8)', source)
        self.assertIn('DocumentClient.fast.importPreparedMarkdown', source)
        opening = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift').read_text().split('public override func open()', 1)[1].split('public override func cancelFetching()', 1)[0]
        self.assertIn('openFileGeneration == generation', opening)
        self.assertIn('openFileDisposable.set((markdownWebpage(', opening)

    def test_native_web_svg_uses_document_service(self):
        source = (ROOT / 'packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift').read_text()
        favicon = source.split('public func fetchFavicon(', 1)[1].split('public ', 1)[0]
        self.assertNotIn('isolatedDrawSvgImageNano(', favicon)
        self.assertIn('DocumentImageImport(faviconSize:', favicon)
        self.assertIn('importer.cancel()', favicon)

    def test_svg_paste_uses_document_pixels(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift').read_text()
        body = source.split('private class func importImage(', 1)[1]
        self.assertIn('public.svg-image', body)
        self.assertIn('DocumentClient.fast.renderPDFNatural', body)
        self.assertIn('putToTemp(image:', body)
        self.assertIn('importImage(imageData: imageData, typeIdentifier: imageType)', source)

if __name__ == '__main__':
    unittest.main()
