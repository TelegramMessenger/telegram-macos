from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[4]


def read(path):
    return (ROOT / path).read_text()


class RoundSixTests(unittest.TestCase):
    def test_javascript_dialogs_use_literal_attributed_messages(self):
        source = read('packages/WebAppUI/Sources/WebAppUI/WebpageModalController.swift')
        confirm = source.split('runJavaScriptConfirmPanelWithMessage', 1)[1].split('runJavaScriptAlertPanelWithMessage', 1)[0]
        alert = source.split('runJavaScriptAlertPanelWithMessage', 1)[1].split('@available', 1)[0]
        for method in [confirm, alert]:
            self.assertIn('attributedInfo:', method)
            self.assertIn('message.utf16.prefix(16_384)', method)
        self.assertIn('information: nil', confirm)
        self.assertIn('info: nil', alert)

    def test_bot_location_and_gift_names_bypass_downstream_markdown(self):
        source = read('packages/WebAppUI/Sources/WebAppUI/BrowserLocationAction.swift')
        self.assertIn('values.render(', source)
        self.assertIn('attributedInfo:', source)
        source = read('packages/StarsUI/Sources/StarsUI/PreviewStarGiftController.swift')
        self.assertIn('giftSendUpgradeInfo(values.insert(', source)
        self.assertNotIn('.markdown(strings().giftSendUpgradeInfo', source)
        self.assertIn('text: .attributed(upgradeInfo)', source)

    def test_forward_topic_titles_bypass_menu_markdown(self):
        source = read('packages/ChatUI/Sources/ChatUI/MessageReadMenuItem.swift')
        method = source.split('private func forwardTopicMenuItem(', 1)[1].split('public final class ReactionPeerMenu', 1)[0]
        self.assertIn('menuItem.attributedTitle =', method)
        self.assertLess(method.index('menuItem.title = threadPeer.displayTitle'), method.index('menuItem.attributedTitle ='))

    def test_signed_proxy_forwards_lockdown_method(self):
        source = read('tools/tests/docs-p2-lab/Sources/DocsP2Lab/main.swift')
        proxy = source.split('final class Proxy:', 1)[1].split('final class Store', 1)[0]
        self.assertIn('func importLockdownMarkdown(', proxy)
        self.assertIn('let method = service.importLockdownMarkdown', proxy)
        self.assertIn('method(data, request, arriving, imageWithAlt, image, reply)', proxy)

    def test_signed_runner_typechecks_complete_lab_at_1013(self):
        source = read('tools/tests/docs-p2-lab/signed-run.sh')
        line = next(line for line in source.splitlines() if '"$lab_root/typecheck.py"' in line)
        self.assertIn('"$lab_output/package"', line)
        source = read('tools/tests/docs-p2-lab/typecheck.py')
        self.assertIn("for module in ['DocsP2Lab', 'DocsP2Service']:", source)
