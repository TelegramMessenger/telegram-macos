from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[4]


class RoundThreeTests(unittest.TestCase):
    def test_history_and_forwarding_do_not_parse_model_text_locally(self):
        for name in ['AIAssistantHistory.swift', 'AIAssistantForwardPlan.swift']:
            source = (ROOT / 'tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent' / name).read_text()
            self.assertNotIn('AIAssistantMarkdown.parse(', source)
        forward = (ROOT / 'packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantForwardObject.swift').read_text()
        self.assertIn('preparedSteps', forward)
        self.assertIn('preparedSteps(records, files: files) |> deliverOnMainQueue', forward)

    def test_agent_commands_import_markdown_before_mutating_messages(self):
        for path in ['TelegramAgentEnvironment.swift', 'LocalAgentEngineService.swift', 'Areas/StoriesAndStickersActions.swift']:
            source = (ROOT / 'tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent' / path).read_text()
            self.assertNotIn('AIAssistantMarkdown.parse(', source)
            self.assertIn('importMarkdown(', source)

    def test_received_formula_never_constructs_a_source_parsing_block(self):
        source = (ROOT / 'packages/InstantPageRendering/Sources/InstantPageRendering/MarkdownInstantPage.swift').read_text()
        self.assertNotIn('.formula(latex: formula', source)
        self.assertIn('resolveFormula', source)

    def test_external_gift_names_are_literal_attributes(self):
        for path in ['BoostUI/Sources/BoostUI/GiftLinkModalController.swift', 'StarsUI/Sources/StarsUI/Star_Subscription.swift', 'StarsUI/Sources/StarsUI/StarGift_Nft_Controller.swift']:
            source = (ROOT / 'packages' / path).read_text()
            for line in source.splitlines():
                if 'parseMarkdownIntoAttributedString' in line:
                    self.assertNotIn('displayTitle', line)
                    self.assertNotIn('ownerName', line)
                    self.assertNotIn('address.prefixWithDots', line)

    def test_full_quicklook_uses_complete_document_output(self):
        source = (ROOT / 'packages/GalleryUI/Sources/GalleryUI/QuickLookPreview.swift').read_text()
        self.assertIn('DocumentFilePreview.prepareDocument', source)

    def test_external_url_rows_supply_bounded_literal_layouts(self):
        for path in [
            'BoostUI/Sources/BoostUI/GiftLinkModalController.swift',
            'BoostUI/Sources/BoostUI/BoostChannelModalController.swift',
            'AffiliateUI/Sources/AffiliateUI/Affiliate_LinkPreview.swift',
            'PremiumUI/Sources/PremiumUI/PremiumBoardingController.swift',
            'CallsUI/Sources/CallsUI/GroupCallInviteLinkController.swift',
            'BusinessUI/Sources/BusinessUI/BusinessChatbotController.swift',
        ]:
            source = (ROOT / 'packages' / path).read_text()
            with self.subTest(path=path):
                self.assertIn('let linkLayout = TextViewLayout(NSAttributedString', source)
                self.assertIn('.utf16.prefix(16_384)', source)
                self.assertIn('textLayout: linkLayout', source)
                for line in source.splitlines():
                    if 'GeneralBlockTextRowItem(' in line and any(value in line for value in ['text: state.link', 'text: state.program', 'text: link,', 'text: arguments.context.meUrlPrefix']):
                        self.fail('External URL reaches the Markdown argument: ' + line)

    def test_svg_documents_do_not_use_wallpaper_masks(self):
        source = (ROOT / 'packages/DocumentXPC/Sources/DocumentXPC/DocumentFilePreview.swift').read_text()
        self.assertNotIn('client.wallpaperSVG', source)


if __name__ == '__main__':
    unittest.main()
