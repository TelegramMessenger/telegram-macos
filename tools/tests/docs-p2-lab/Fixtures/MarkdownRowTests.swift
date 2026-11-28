import AppKit
import XCTest
import DocumentXPC
import DocumentServer

extension CGFloat { static let text: CGFloat = 14 }
extension NSFont { static func normal(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size) } }
struct Colors { let text = NSColor.black; let link = NSColor.blue }
struct Theme { let colors = Colors() }
let theme = Theme()
enum GeneralViewType { case singleItem }
final class TextViewLayout {
    let attributedString: NSAttributedString
    init(_ text: NSAttributedString) { attributedString = text }
}
class GeneralBlockTextRowItem {
    var layout: TextViewLayout
    var updates = 0
    init(_ size: NSSize, stableId: AnyHashable, viewType: GeneralViewType, text: String, font: NSFont, color: NSColor, textLayout: TextViewLayout) {
        XCTAssertEqual(text, "")
        self.layout = textLayout
    }
    func updateTextLayout(_ value: TextViewLayout) { layout = value; updates += 1 }
}
struct GeneralRowsHooks {
    static let shared = GeneralRowsHooks()
    func linkAttribute(_ url: String, _ handler: @escaping (String) -> Void) -> (String, Any) { (NSAttributedString.Key.link.rawValue, url) }
}
enum AIAssistantMarkdown {
    static func filteredDisplay(_ value: DocumentInlineMarkdown) -> DocumentInlineMarkdown { value }
}
final class DocumentClient {
    struct Pending {
        let data: Data
        let request: DocumentCancellation
        let completion: (DocumentInlineMarkdown?) -> Void
    }
    static let fast = DocumentClient()
    var pending: [Pending] = []
    func importInlineMarkdown(data: Data, completion: @escaping (DocumentInlineMarkdown?) -> Void) -> DocumentCancellation {
        let request = DocumentCancellation()
        pending.append(.init(data: data, request: request, completion: completion))
        return request
    }
}

__ROW__

final class MarkdownRowTests: XCTestCase {
    override func setUp() { DocumentClient.fast.pending.removeAll() }
    func drain() {
        let done = expectation(description: "delivery")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }
    func testTaskPlaceholderThenSanitizedFormattingWithoutLocalParser() throws {
        let row = AIAssistantMarkdownRowItem(.zero, stableId: 1, viewType: .singleItem, markdown: "hello* **bold**")
        XCTAssertEqual(row.layout.attributedString.string, "hello* **bold**")
        XCTAssertEqual(row.updates, 0)
        let pending = DocumentClient.fast.pending[0]
        pending.completion(DocumentInlineMarkdownParser.parse(data: pending.data, arriving: false))
        drain()
        XCTAssertEqual(row.layout.attributedString.string, "hello* bold")
        XCTAssertEqual(row.updates, 1)
        let font = try XCTUnwrap(row.layout.attributedString.attribute(.font, at: 7, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
    }
    func testFailureKeepsPlaceholderWithoutLocalFallbackOrRetry() {
        let row = AIAssistantMarkdownRowItem(.zero, stableId: 1, viewType: .singleItem, markdown: "hello*")
        DocumentClient.fast.pending[0].completion(nil)
        drain()
        XCTAssertEqual(row.layout.attributedString.string, "hello*")
        XCTAssertEqual(row.updates, 0)
        XCTAssertEqual(DocumentClient.fast.pending.count, 1)
    }
    func testRowTeardownCancelsAndLateCallbackCannotRetainOwner() {
        var row: AIAssistantMarkdownRowItem? = AIAssistantMarkdownRowItem(.zero, stableId: 1, viewType: .singleItem, markdown: "hello*")
        weak var weakRow = row
        row = nil
        XCTAssertNil(weakRow)
        XCTAssertTrue(DocumentClient.fast.pending[0].request.isCancelled)
        DocumentClient.fast.pending[0].completion(.init(text: "late", entities: [], wantsPage: false))
        drain()
        XCTAssertNil(weakRow)
    }
    func testOversizeSourceDoesNotDispatchAndPlaceholderIsBounded() {
        let row = AIAssistantMarkdownRowItem(.zero, stableId: 1, viewType: .singleItem, markdown: String(repeating: "x", count: 2_097_153))
        XCTAssertEqual(row.layout.attributedString.length, 400_000)
        XCTAssertTrue(DocumentClient.fast.pending.isEmpty)
    }
}
