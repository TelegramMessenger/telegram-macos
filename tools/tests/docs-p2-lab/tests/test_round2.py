from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[4]


class RoundTwoTests(unittest.TestCase):
    def test_received_preview_routing_uses_mime_when_extension_is_missing(self):
        for path in ['GalleryUI/Sources/GalleryUI/QuickLookPreview.swift', 'ChatUI/Sources/ChatUI/ChatFileContentView.swift', 'ChatUI/Sources/ChatUI/ChatInputStagedFilesView.swift']:
            source = (ROOT / 'packages' / path).read_text()
            self.assertIn('DocumentFilePreview.format(', source)
            self.assertIn('mimeType:', source)

    def test_story_submission_invalidates_pastes_before_capturing_draft(self):
        source = (ROOT / 'packages/StoriesUI/Sources/StoriesUI/StoryModalController.swift').read_text()
        send = source.split('let sendText: (ChatTextInputState,', 1)[1].split('let resolveOrigin:', 1)[0]
        self.assertIn('chatInteraction.invalidateDocumentPastes()', send)
        self.assertLess(send.index('chatInteraction.invalidateDocumentPastes()'), send.index('let draftAction ='))

    def test_file_previews_route_before_quicklook_and_generic_images(self):
        source = (ROOT / 'packages/GalleryUI/Sources/GalleryUI/QuickLookPreview.swift').read_text().split('private func open(path:', 1)[1]
        self.assertLess(source.index('DocumentFilePreview.prepare'), source.index('QuickLookPreviewItem(with:'))
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatInputStagedFilesView.swift').read_text().split('private static func thumbnail(', 1)[1]
        self.assertLess(source.index('DocumentFilePreview.prepare'), source.index('if file.isImage'))

    def test_old_system_markdown_uses_isolated_preview(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift').read_text().split('public override func open()', 1)[1].split('public override func cancelFetching()', 1)[0]
        self.assertIn('if #available(macOS 12.0, *)', source)
        self.assertIn('DocumentFilePreview.format', (ROOT / 'packages/GalleryUI/Sources/GalleryUI/QuickLookPreview.swift').read_text())

    def test_assistant_display_does_not_parse_source_locally(self):
        source = (ROOT / 'packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift').read_text()
        self.assertNotIn('AIAssistantMarkdown.parse(', source)
        self.assertNotIn('AIAssistantMarkdown.wantsPage(', source)
        self.assertIn('DocumentClient.fast.importInlineMarkdown', source)

    def test_wallpaper_routes_are_async_documents(self):
        for name in ['FetchCachedRepresentations', 'WallpaperCache']:
            source = (ROOT / ('packages/TelegramMediaUtils/Sources/TelegramMediaUtils/' + name + '.swift')).read_text()
            self.assertNotIn('isolatedDrawSvgImageNano(', source)
            self.assertNotIn('isolatedSVGSlotsData(', source)
            self.assertIn('DocumentClient.fast.wallpaperSVG', source)
        source = (ROOT / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/MediaUtils.swift').read_text()
        self.assertNotIn('isolatedRenderPreparedImage(', source)
        self.assertIn('DocumentClient.fast.preparedSVG', source)

    def test_markdown_preparation_is_not_in_app(self):
        source = (ROOT / 'packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift').read_text()
        self.assertNotIn('markdownPreparedSource(', source)
        self.assertNotIn('markdownPassesPreflight(', source)
        self.assertIn('DocumentClient.fast.importPreparedMarkdown', source)

    def test_svg_preview_and_favicon_do_not_enter_image_decode_first(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift').read_text().split('public override func open()', 1)[1]
        self.assertLess(source.index('DocumentFilePreview.format'), source.index('media.isGraphicFile'))
        source = (ROOT / 'packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift').read_text().split('public func fetchFavicon(', 1)[1].split('public ', 1)[0]
        self.assertNotIn('NSImage(isolatedData:', source)
        self.assertIn('DocumentImageImport(', source)

    def test_staged_document_requests_cancel_on_rebind(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatInputStagedFilesView.swift').read_text()
        self.assertIn('thumbnailRequest?.cancel()', source)
        self.assertIn('deinit { thumbnailRequest?.cancel() }', source)

    def test_named_peer_markdown_routes_insert_literals_after_parsing(self):
        for path in ['ChatUI/Sources/ChatUI/ChatEmptyPeerItem.swift', 'PremiumUI/Sources/PremiumUI/PremiumBoardingHeaderItem.swift', 'ChannelAdminUI/Sources/ChannelAdminUI/ChannelEventLogItem.swift']:
            source = (ROOT / 'packages' / path).read_text()
            self.assertIn('MarkdownTemplateValues()', source)
            self.assertIn('markdownValues.insert(', source)
            self.assertIn('markdownValues.render(', source)

    def test_plain_fallback_bounds_combining_marks_and_surrogates(self):
        paths = ['packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift', 'packages/InputView/Sources/InputView/ChatInputTextView.swift']
        expressions = []
        for path in paths:
            source = (ROOT / path).read_text()
            if 'InputPasteboardParser' in path:
                expression = source.split('let fallback = ', 1)[1].split('\n', 1)[0]
                expression = expression.replace('pasteboard.string(forType: .string)', 'Optional(text)')
                expression = '(' + expression + ')!'
            else:
                expression = source.split('private func processExternalRichText', 1)[1].split('insertText(', 1)[1].split(', replacementRange:', 1)[0]
            expressions.append(expression)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'main.swift'
            checks = '\n'.join('let value' + str(i) + ' = ' + expression + '\nprecondition(value' + str(i) + '.utf16.count <= 400_000)\nprecondition(value' + str(i) + '.utf8.count <= 2_097_152)' for i, expression in enumerate(expressions))
            path.write_text('import Foundation\nfor text in ["a" + String(repeating: "\\u{301}", count: 2_100_000), String(repeating: "a", count: 399_999) + "😀", "small"] {\n' + checks + '\n}\n')
            result = subprocess.run(['xcrun', 'swift', '-module-cache-path', '/tmp/docs-p2-night2-module-cache', str(path)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr[-2000:])


if __name__ == '__main__':
    unittest.main()
