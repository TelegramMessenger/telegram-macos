from pathlib import Path
import unittest

import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from document_phase_one_sources import deferred_repository

ROOT = Path(__file__).resolve().parents[3]
ROOT = deferred_repository(ROOT)


class MarkdownAsyncWiringTests(unittest.TestCase):
    def test_received_markdown_awaits_isolated_images_before_preview(self):
        source = (ROOT / 'packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift').read_text()
        opening = source[source.index('    public override func open()'):source.index('    public override func cancelFetching()')]
        self.assertIn('openFileDisposable.set((markdownWebpage(', opening)
        self.assertIn('deliverOnMainQueue', opening)
        self.assertIn('self.parent?.id == parent.id', opening)
        self.assertIn('self.media?.id == media.id', opening)
        self.assertIn('openFileGeneration', opening)

    def test_image_preparation_uses_cancellable_pdf_service_without_text(self):
        source = (ROOT / 'packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift').read_text()
        self.assertIn('private func markdownPrepareDataImages(', source)
        self.assertIn('DocumentClient.shared.renderPDFNatural(data: data, includeText: false)', source)
        self.assertIn('return ActionDisposable { request.cancel() }', source)
        self.assertNotIn('NSImage(data:', source)
        self.assertNotIn('DispatchSemaphore', source)
        self.assertIn('resolvedImages[imageUrl] ?? markdownResolveImageSource', source)


if __name__ == '__main__':
    unittest.main()
