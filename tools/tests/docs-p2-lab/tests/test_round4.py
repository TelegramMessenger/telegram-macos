from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[4]


def read(path):
    return (ROOT / path).read_text()


class RoundFourTests(unittest.TestCase):
    def test_task_and_automation_use_service_rows(self):
        for name in ['AIAssistantTaskController', 'AIAssistantAutomationController']:
            source = read(f'packages/AIAssistantUI/Sources/AIAssistantUI/{name}.swift')
            for value in ['prompt', 'entry.text', 'result', 'instructions', 'last']:
                self.assertNotIn(f'viewType: .singleItem, text: {value},', source)
            self.assertIn('AIAssistantMarkdownRowItem(', source)

    def test_assistant_results_apply_existing_link_policy(self):
        source = read('packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift')
        method = source[source.index('    private func requestInlineMarkdown('):source.index('    private func advanceInlineMarkdown(')]
        self.assertIn('AIAssistantMarkdown.filteredDisplay', method)

    def test_formula_pixels_are_presented_with_reader_style(self):
        source = read('packages/InstantPageRendering/Sources/InstantPageRendering/MarkdownInstantPage.swift')
        method = source[source.index('    public func resolveFormula('):source.index('    public func resolveImage(')]
        self.assertNotIn('theme.colors.text', method)
        self.assertIn('InstantPageFormulaMedia', method)
        for name in ['InstantPageTextItem', 'InstantPageV2Layout']:
            self.assertIn('InstantPageFormulaMedia', read(f'packages/InstantPageRendering/Sources/InstantPageRendering/{name}.swift'))

    def test_named_remote_values_are_inserted_after_template_parsing(self):
        for path in ['ChatUI/Sources/ChatUI/ChatRowItem.swift', 'ChatUI/Sources/ChatUI/ChatServiceItem.swift', 'StarsUI/Sources/StarsUI/Star_Transaction.swift', 'WalletUI/Sources/WalletUI/WalletConnectedAppsController.swift']:
            source = read('packages/' + path)
            if path.endswith('ChatServiceItem.swift'):
                source += '\n'.join(item.read_text() for item in sorted((ROOT / 'packages/ChatUI/Sources/ChatUI').glob('ChatServiceContent*.swift')))
            self.assertIn('MarkdownTemplateValues()', source, path)
        source = read('packages/StarsUI/Sources/StarsUI/Star_Transaction.swift')
        self.assertIn('giftValues.render(text', source)
        self.assertIn('fromValues.render(fromPeer', source)
        self.assertIn('let fromPeer: String = strings().starTransactionUnknwonUser', source)
        self.assertNotIn('parseMarkdownIntoAttributedString(toPeer', source)
        self.assertNotIn('parseMarkdownIntoAttributedString("[\\(state.transaction.id', source)
        self.assertNotIn('parseMarkdownIntoAttributedString("[\\(transactionUrl', source)

    def test_formula_media_survives_engine_wrapping_and_persistence(self):
        source = read('packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageFormulaMedia.swift')
        self.assertIn('InstantPageFormulaMedia: EngineCustomMedia', source)
        self.assertIn('declareEncodable', source)
        self.assertIn('InstantPageFormulaMedia.register()', read('packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageRenderHooks.swift'))
        self.assertIn('effectiveBlock = .formula(latex: "")', read('packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageV2Layout.swift'))

    def test_resources_are_sealed_inside_contents(self):
        source = read('tools/tests/docs-p2-lab/signed-run.sh')
        self.assertNotIn('cp -R "$lab_binary/SwiftMath_SwiftMath.bundle" "$lab_app/Contents/XPCServices/DocumentFastService.xpc/SwiftMath_SwiftMath.bundle"', source)
        self.assertIn('DocumentFastService.xpc/Contents/Resources', source)
        self.assertIn('cp -R "$lab_binary/SwiftMath_SwiftMath.bundle" "$lab_resources/SwiftMath_SwiftMath.bundle"', source)
        self.assertGreater(source.index('--resource-check'), source.index('\"$lab_app/Contents/MacOS/DocsP2Lab\" \"$lab_output\"'))
        self.assertIn('IMAGE_LAB_SIGN_IDENTITY', source)
        self.assertIn('budget.py', source)


if __name__ == '__main__':
    unittest.main()
