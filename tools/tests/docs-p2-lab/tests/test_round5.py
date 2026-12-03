from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[4]


def read(path):
    return (ROOT / path).read_text()


class RoundFiveTests(unittest.TestCase):
    def test_lockdown_never_preprocesses_remote_markdown_in_host(self):
        source = read('packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantLockdown.swift')
        self.assertNotIn('NSRegularExpression', source)
        self.assertNotIn('func sanitize(', source)
        source = read('packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift')
        self.assertNotIn('AIAssistantLockdown.sanitize', source)
        self.assertIn('lockdown: lockdown', source)

    def test_message_and_preview_share_source_and_policy(self):
        source = read('packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift')
        self.assertGreaterEqual(source.count('inlineMarkdown(record.id, source: source, arriving: arriving)'), 2)
        self.assertIn('cached.lockdown == lockdown', source)

    def test_named_external_values_use_literal_substitution(self):
        for module, name in [('PaymentsUI', 'PaymentsCheckoutRecurrentRowItem'), ('StarsUI', 'GiftingController'), ('StoriesUI', 'StoryInputNotice'), ('AuthUI', 'LoginWidgetConfirmation')]:
            source = read(f'packages/{module}/Sources/{module}/{name}.swift')
            self.assertIn('MarkdownTemplateValues()', source, name)
            self.assertIn('values.render(', source, name)
        source = '\n'.join(path.read_text() for path in sorted((ROOT / 'packages/ChatUI/Sources/ChatUI').glob('ChatServiceItem.swift')) + sorted((ROOT / 'packages/ChatUI/Sources/ChatUI').glob('ChatServiceContent*.swift')))
        for key in ['chatServiceDisabledTheme', 'chatServiceUpdateTheme', 'chatServiceVoiceChatInvitationForYou', 'chatServiceVoiceChatInvitation']:
            self.assertIn(key + '(values.insert(authorName)', source)

    def test_favicon_uses_native_document_renderer_and_actual_baseline(self):
        source = read('packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift')
        self.assertNotIn('wallpaperSVG', source)
        self.assertIn('DocumentImageImport(faviconSize:', source)
        self.assertIn('scale: System.backingScale, allowSVG: url.lowercased().contains(".svg")', source)
        source = read('tools/tests/docs-p2-lab/prepare.py')
        self.assertIn('packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift', source)
        self.assertNotIn('return drawSvgImageNano(data, size, nil)', source)
        self.assertIn('if let image = NSImage(data: data)', source)


if __name__ == '__main__':
    unittest.main()
