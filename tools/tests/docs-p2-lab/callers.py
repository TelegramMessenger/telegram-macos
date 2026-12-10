from pathlib import Path
import json
import os
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
OUT = Path(sys.argv[1]).resolve()
OUT.mkdir(parents=True, exist_ok=True)


def read(path):
    return (ROOT / path).read_text()


def write(target, name, value):
    destination = OUT / target / name
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(value)


helper = read('packages/ChatUI/Sources/ChatUI/ChatDocumentPasteCoordinator.swift').replace('import InputView\n', '').replace('import TGUIKit\n', '')
owner = '''final class Owner {
    let interaction = ChatInteraction()
    let imports = ChatDocumentPasteCoordinator()
    func paste(_ signal: Signal<NSAttributedString, NoError>) {
        imports.paste(signal, interaction: interaction) { attributed, insert in insert(attributed) }
    }
    deinit { imports.dispose() }
}'''
fixture = read('tools/tests/docs-p2-lab/Fixtures/PasteOrderTests.swift').replace('__HELPER__', helper).replace('__OWNER__', owner)
source = read('packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift')
method = source[source.index('    public class func attributedText('):source.index('    public class func getPasteboardUrls(')]
fixture += read('tools/tests/docs-p2-lab/Fixtures/RichPasteFailureTests.swift').replace('__PASTE_METHOD__', method)
write('PasteTests', 'PasteTests.swift', fixture)
source = read('packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift')
methods = source[source.index('    private func removeMarkdownPage('):source.index('    private static let inlineMarkdownLimit:')].replace('private ', '')
properties = source[source.index('    private var markdownPages:'):source.index('    private var parsedMarkdown:')].replace('private ', '')
properties += '\nvar inlineMarkdownRequests: [Int32: (token: UUID, request: ImportRequest)] = [:]\n'
properties += '\nvar inlineMarkdownPending = Set<Int32>()\nfunc advanceInlineMarkdown() {}\n'
hook = read('packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChats.swift').split('    public static var markdownPage:', 1)[1].split('\n', 1)[0]
fixture = read('tools/tests/docs-p2-lab/Fixtures/AssistantMarkdownTests.swift').replace('__METHODS__', methods).replace('__PROPERTIES__', properties).replace('__HOOK__', hook).replace('struct History {', 'struct History {\n    var isStorageAvailable = true')
write('AssistantTests', 'AssistantTests.swift', fixture)
source = read('packages/InstantPageRendering/Sources/InstantPageRendering/MarkdownInstantPage.swift')
body = source[source.index('public func markdownInstantPage('):source.index('@available(macOS 12.0, *)\nprivate func markdownWebpage(', source.index('public func markdownInstantPage('))].replace('public func', 'func', 1)
fixture = read('tools/tests/docs-p2-lab/Fixtures/InstantPageImportTests.swift').replace('__IMPORT__', body)
fixture = fixture.replace('    guard context.resolvedImages["prepared"] == 1 else { return nil }\n', '')
fixture = fixture.replace('func makeAttributedString(baseURL: URL)', 'func makeAttributedString(baseURL: URL?)').replace('text + baseURL.lastPathComponent', 'text + (baseURL?.lastPathComponent ?? "")')
fixture = fixture.replace('func importMarkdown(data: Data, completion:', 'func importPreparedMarkdown(data: Data, completion:').replace('(ImportedMarkdown?) -> Void', '(DocumentPreparedMarkdown?) -> Void')
fixture = fixture.replace('completion(ImportedMarkdown(text: String(data: data, encoding: .utf8)!))', 'completion(data.isEmpty ? nil : DocumentPreparedMarkdown(markdown: ImportedMarkdown(text: String(data: data, encoding: .utf8)!)))')
fixture = fixture.replace('formulasByPlaceholder: [String: String]', 'formulasByPlaceholder: [String: MarkdownFormulaDescriptor]')
fixture += """
struct DocumentTextPolicy { static let maximumInputBytes = 2_097_152 }
enum MarkdownFormulaMode { case block, inline }
struct MarkdownFormulaDescriptor { let placeholder: String; let latex: String; let mode: MarkdownFormulaMode; let raster: DocumentFormulaRaster? }
struct MarkdownPreparedSource { let text: String; let formulasByPlaceholder: [String: MarkdownFormulaDescriptor] }
struct DocumentFormulaRaster {}
struct DocumentPreparedMarkdown {
    struct Formula { let placeholder: String; let latex: String; let block: Bool; let raster: DocumentFormulaRaster? }
    let markdown: ImportedMarkdown
    var formulas: [Formula] { [] }
}
"""
fixture = fixture.replace('receivedbaselinkedreceived.md', 'receivedlinkedreceived.md').replace('testAssistantUsesImportAndPreparedImagesAndPreservesLinksAndBaseURL', 'testAssistantUsesStrictImportAndPreservesDocumentURL')
write('AssistantTests', 'InstantPageImportTests.swift', fixture)
source = read('packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift')
opening = source[source.index('    public override func open()'):source.index('    public override func cancelFetching()')].replace('public override func', 'func')
a = source.index('        if self.parent?.id != parent?.id || self.media?.id != media.id {')
update = source[a:source.index('        let file:TelegramMediaFile', a)]
fixture = read('tools/tests/docs-p2-lab/Fixtures/MarkdownOpenTests.swift').replace('__OPEN__', opening).replace('__UPDATE__', update)
fixture = fixture.replace('enum LockdownContentPolicy', 'enum Rule { case allow }\nfunc lockdownFileRule(_ file: TelegramMediaFile) -> Rule { .allow }\nenum LockdownContentPolicy')
fixture = fixture.replace('    func reportMediaOpen() {}', '    func reportMediaOpen() {}\n    var placeholders = 0\n    func shake() { placeholders += 1 }')
fixture = fixture.replace('testParseFailureRetainsQuickLookFallback', 'testParseFailureKeepsPlaceholderWithoutQuickLook').replace('XCTAssertEqual(ChatMediaUIHooks.shared.quickLooks, [1])', 'XCTAssertEqual(view.placeholders, 1)\n        XCTAssertTrue(ChatMediaUIHooks.shared.quickLooks.isEmpty)')
preview = read('packages/DocumentXPC/Sources/DocumentXPC/DocumentFilePreview.swift')
fixture += '\n' + preview[preview.index('public enum DocumentFilePreview'):preview.index('    static func read(')] + '}\n'
write('OpenTests', 'OpenTests.swift', fixture)
source = read('packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift')
a = source.index('    private class func importImage(')
body = source[a:source.rfind('}')].replace('private class func', 'class func', 1)
write('SVGPasteTests', 'SVGPasteTests.swift', read('tools/tests/docs-p2-lab/Fixtures/SVGPasteTests.swift').replace('__IMPORT__', body))
markdown = read('packages/TGUIKit/Sources/Markdown.swift').replace('import ColorPalette\n', '')
extensions = read('packages/TGUIKit/Sources/Extensions.swift')
bold = extensions[extensions.index('public extension NSAttributedString {\n    func detectBold('):extensions.index('    func removeWhitespaceFromQuoteAttribute()')].replace('string.nsstring', '(string as NSString)') + '}\n'
strings = dict(re.findall(r'^"([^"\n]+)" = "(.*)";', (ROOT / 'Telegram-Mac/en.lproj/Localizable.strings').read_text(encoding='utf-16'), re.MULTILINE))
keys = ['Chat.Service.UpdateTheme', 'Chat.Service.DisabledTheme', 'Chat.Service.VoiceChatInvitationForYou', 'Chat.Service.VoiceChatInvitation', 'Payments.Recurrent.Accept', 'Payments.NonRecurrent.Accept', 'Gifting.Premium.Info', 'Gifting.StarGift.Info', 'StoryInput.PremiumRequiredState', 'LoginWidget.PermissionApplyTo', 'Gift.Send.Upgrade.Info', 'WebApp.LocationPermission.Text']
templates = '[' + ','.join('"' + strings[key] + '"' for key in keys) + ']'
write('TemplateTests', 'MarkdownTemplateTests.swift', read('tools/tests/docs-p2-lab/Fixtures/MarkdownTemplateTests.swift').replace('__MARKDOWN__', markdown).replace('__BOLD__', bold).replace('__TEMPLATES__', templates))

alerts = read('packages/AlertsUI/Sources/AlertsUI/Alerts.swift')
alerts = alerts[alerts.index('public func alert('):alerts.index('public func verifyAlertSignal(')]
web = read('packages/WebAppUI/Sources/WebAppUI/WebpageModalController.swift')
web = web[web.index('    public func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage'):web.index('    @available(macOS 12.0, *)', web.index('runJavaScriptAlertPanelWithMessage'))]
location = read('packages/WebAppUI/Sources/WebAppUI/BrowserLocationAction.swift')
location = location[location.index('        private func askPermission()'):location.index('        private func savePermission(')].replace('private func', 'func')
menu = read('packages/ChatUI/Sources/ChatUI/MessageReadMenuItem.swift')
menu = menu[menu.index('private func forwardTopicMenuItem('):menu.index('public final class ReactionPeerMenu')].replace('private func', 'func')
gift = read('packages/StarsUI/Sources/StarsUI/PreviewStarGiftController.swift')
gift = gift[gift.index('            let values = MarkdownTemplateValues()', gift.index('strings().giftSendUpgrade(')):gift.index('            entries.append(.desc', gift.index('            let upgradeInfo ='))]
gift = gift.replace('state.peer._asPeer().displayTitle', 'name').replace('arguments.previewUpgrade(gift)', 'action()')
menu_row = read('packages/TGUIKit/Sources/AppMenuRowItem.swift')
menu_row = menu_row[menu_row.index('        let textColor = presentation.primaryColor(item)'):menu_row.index('        self.text = TextViewLayout(attr,')]
fixture = read('tools/tests/docs-p2-lab/Fixtures/ExternalCallerTests.swift').replace('__ALERTS__', alerts).replace('__WEB__', web).replace('__LOCATION__', location).replace('__MENU__', menu).replace('__GIFT__', gift).replace('__MENU_ROW__', menu_row)
write('TemplateTests', 'ExternalCallerTests.swift', fixture)
proxy = read('tools/tests/docs-p2-lab/Sources/DocsP2Lab/main.swift')
proxy = proxy[proxy.index('final class ServiceConnection:'):proxy.index('final class Store')]
write('LabProxyTests', 'LabProxyTests.swift', read('tools/tests/docs-p2-lab/Fixtures/LabProxyTests.swift').replace('__PROXY__', proxy))

inline = read('packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift')
message = inline[inline.index('                let source = text.trimmingCharacters', inline.index('            let locked = AIAssistantLockdown.isOn')):inline.index('                text = parsed.text', inline.index('            let locked = AIAssistantLockdown.isOn'))]
preview = inline[inline.index('    private func preparedPreview('):inline.index('    func refreshStoredPreview()')]
inline = inline[inline.index('    private func inlineMarkdown('):inline.index('    private func unreadAnchor()')]
inline += preview
lockdown = read('packages/DocumentXPC/Sources/DocumentXPC/DocumentMarkdownLockdown.swift')
policy = read('tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/AIAssistantMarkdownImport.swift')
policy = policy[policy.index('    public static func filteredDisplay('):policy.index('    public static func importText(')]
schema = read('packages/DocumentXPC/Sources/DocumentXPC/DocumentInlineMarkdown.swift')
write('InlineTests', 'InlineMarkdownTests.swift', read('tools/tests/docs-p2-lab/Fixtures/InlineMarkdownTests.swift').replace('__METHOD__', inline).replace('__SCHEMA__', schema).replace('__FILTER__', policy).replace('__LOCKDOWN__', lockdown).replace('__MESSAGE__', message))
agent = read('tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/AIAssistantMarkdownImport.swift')
forward = read('tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/AIAssistantForwardPlan.swift')
for module in ['Postbox', 'TelegramCore']:
    agent = agent.replace('import ' + module + '\n', '')
    forward = forward.replace('import ' + module + '\n', '')
forward = forward.replace('public ', '')
agent = agent.replace('public ', '')
write('AgentTests', 'AgentMarkdownTests.swift', read('tools/tests/docs-p2-lab/Fixtures/AgentMarkdownTests.swift').replace('__IMPORT__', agent).replace('__FORWARD__', forward))
row = read('packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantMarkdownRowItem.swift')
for module in ['TGUIKit', 'TelegramTheme', 'GeneralRows', 'LocalAgent']:
    row = row.replace('import ' + module + '\n', '')
write('RowTests', 'MarkdownRowTests.swift', read('tools/tests/docs-p2-lab/Fixtures/MarkdownRowTests.swift').replace('__ROW__', row))
media = read('packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageFormulaMedia.swift').replace('import Postbox\n', '').replace('import TelegramCore\n', '')
math = read('packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageMath.swift')
math = math[math.index('public enum InstantPageMathMode'):math.index('public func instantPageMathAttachment(')]
write('FormulaTests', 'FormulaMediaTests.swift', read('tools/tests/docs-p2-lab/Fixtures/FormulaMediaTests.swift').replace('__MEDIA__', media).replace('__MATH_TYPES__', math))
dependency = json.dumps(str(ROOT / 'submodules/telegram-ios/submodules/SSignalKit'))
manifest = '// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "DocsP2Callers", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ' + dependency + '), .package(path: ' + json.dumps(str(ROOT / 'packages/DocumentXPC')) + ')], targets: ['
manifest += ','.join('.testTarget(name: "' + name + '", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "' + name + '")' for name in ['PasteTests', 'AssistantTests', 'OpenTests', 'SVGPasteTests', 'TemplateTests', 'InlineTests'])
manifest += ',.testTarget(name: "LabProxyTests", dependencies: [.product(name: "DocumentXPC", package: "DocumentXPC")], path: "LabProxyTests")'
manifest += ',.testTarget(name: "FormulaTests", dependencies: [.product(name: "DocumentXPC", package: "DocumentXPC"), .product(name: "DocumentServer", package: "DocumentXPC")], path: "FormulaTests")'
manifest += ',.testTarget(name: "RowTests", dependencies: [.product(name: "DocumentXPC", package: "DocumentXPC"), .product(name: "DocumentServer", package: "DocumentXPC")], path: "RowTests")'
manifest += ',.testTarget(name: "AgentTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "DocumentXPC", package: "DocumentXPC"), .product(name: "DocumentServer", package: "DocumentXPC")], path: "AgentTests")])\n'
(OUT / 'Package.swift').write_text(manifest)
env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(OUT / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(OUT / 'module-cache'))
raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(OUT), '--scratch-path', str(OUT / 'build'), '--cache-path', str(OUT / 'cache'), '--config-path', str(OUT / 'config'), '--security-path', str(OUT / 'security'), '--disable-sandbox', '--build-system', 'native', '--jobs', '6'], env=env).returncode)
