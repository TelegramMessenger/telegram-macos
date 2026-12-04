import XCTest
@testable import LocalAgent

final class AIAssistantNamedAttachmentTests: LocalAgentTestCase {
    func testAnAttachmentIsSentUnderTheNameTheAgentGaveIt() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("named-attachment-\(UUID().uuidString)", isDirectory: true)
        AIAssistantTestStorage.configure(directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = AIAssistantHistory(directory: directory)
        let data = Data("<html>nick</html>".utf8)
        let stored = try XCTUnwrap(history.storeAttachment(data, name: "nick.html"))
        XCTAssertNotEqual(stored, "nick.html")
        let attachment = AIAssistantRecord.Attachment(fileName: stored, name: "nick.html", mimeType: "text/html", size: Int64(data.count))
        let record = history.append(outgoing: false, text: "Генератор ников", attachment: attachment)
        let named = history.namedAttachmentURL(attachment)
        XCTAssertEqual(named.lastPathComponent, "nick.html")
        XCTAssertEqual(try Data(contentsOf: named), data)
        XCTAssertEqual(history.namedAttachmentURL(attachment), named, "asking again reuses the same file")
        XCTAssertNil(record.sentTo)
        history.update(id: record.id) { $0.sentTo = "vl" }
        XCTAssertEqual(AIAssistantHistory(directory: directory).records.first?.sentTo, "vl", "the Sent state survives reopening the chat")
        XCTAssertEqual(AIAssistantHistory.shownFileName("../../etc/pass:wd"), "pass-wd")
        XCTAssertEqual(AIAssistantHistory.shownFileName(".."), "")
        let unnamed = AIAssistantRecord.Attachment(fileName: stored, name: "", mimeType: "text/html", size: 1)
        XCTAssertEqual(history.namedAttachmentURL(unnamed), history.attachmentURL(unnamed))
    }
}
