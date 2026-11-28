
final class NSPasteboard {
    struct PasteboardType: Hashable {
        let value: String
        static let rtf = Self(value: "rtf")
        static let rtfd = Self(value: "rtfd")
        static let html = Self(value: "html")
        static let string = Self(value: "string")
    }
    private var data: [PasteboardType: Data] = [:]
    static func withUniqueName() -> NSPasteboard { NSPasteboard() }
    func releaseGlobally() {}
    func setData(_ value: Data, forType type: PasteboardType) { data[type] = value }
    func setString(_ value: String, forType type: PasteboardType) { data[type] = Data(value.utf8) }
    func data(forType type: PasteboardType) -> Data? { data[type] }
    func string(forType type: PasteboardType) -> String? { data[type].flatMap { String(data: $0, encoding: .utf8) } }
}

enum DocumentTextFormat { case rtf, rtfd, html }
struct PastePayload {
    let value: String
    func makeAttributedString() -> NSAttributedString? { NSAttributedString(string: value) }
}
final class PasteRequest { func cancel() {} }
final class DocumentClient {
    static let fast = DocumentClient()
    var completion: ((PastePayload?) -> Void)?
    func importSanitizedText(data: Data, format: DocumentTextFormat, completion: @escaping (PastePayload?) -> Void) -> PasteRequest {
        self.completion = completion
        return PasteRequest()
    }
}
final class InputPasteboardParser {
__PASTE_METHOD__
}
final class RichPasteFailureTests: XCTestCase {
    func testRichOnlyFailurePreservesSelectedDraftAndSelection() {
        for type in [NSPasteboard.PasteboardType.rtf, .rtfd] {
            let pasteboard = NSPasteboard.withUniqueName()
            pasteboard.setData(Data("invalid rich input".utf8), forType: type)
            let owner = Owner()
            owner.interaction.edit("existing draft", selection: 0..<8)
            owner.paste(InputPasteboardParser.attributedText(pasteboard)!)
            DocumentClient.fast.completion?(nil)
            XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "existing draft")
            XCTAssertEqual(owner.interaction.presentation.effectiveInput.selectionRange, 0..<8)
            XCTAssertTrue(owner.interaction.observers.isEmpty)
            pasteboard.releaseGlobally()
        }
    }
    func testEmptyFallbackAndEmptySanitizedImportPreserveSelection() {
        for payload: PastePayload? in [nil, PastePayload(value: "")] {
            let pasteboard = NSPasteboard.withUniqueName()
            pasteboard.setData(Data("rich input".utf8), forType: .rtf)
            pasteboard.setString("", forType: .string)
            let owner = Owner()
            owner.interaction.edit("draft", selection: 0..<5)
            owner.paste(InputPasteboardParser.attributedText(pasteboard)!)
            DocumentClient.fast.completion?(payload)
            XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, "draft")
            XCTAssertEqual(owner.interaction.presentation.effectiveInput.selectionRange, 0..<5)
            pasteboard.releaseGlobally()
        }
    }
    func testPlainFallbackAndSuccessfulRichImportStillReplaceSelection() {
        for payload: PastePayload? in [nil, PastePayload(value: "imported")] {
            let pasteboard = NSPasteboard.withUniqueName()
            pasteboard.setData(Data("rich input".utf8), forType: .rtf)
            pasteboard.setString("fallback", forType: .string)
            let owner = Owner()
            owner.interaction.edit("old draft", selection: 0..<3)
            owner.paste(InputPasteboardParser.attributedText(pasteboard)!)
            DocumentClient.fast.completion?(payload)
            XCTAssertEqual(owner.interaction.presentation.effectiveInput.inputText, (payload?.value ?? "fallback") + " draft")
            pasteboard.releaseGlobally()
        }
    }
}
