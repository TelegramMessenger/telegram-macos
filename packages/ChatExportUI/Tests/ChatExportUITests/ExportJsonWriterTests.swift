import Foundation
import XCTest
@testable import ChatExportUI

final class ExportJsonWriterTests: XCTestCase {
    func testEmptyLargeAndUnicodeTextIsWrittenWhole() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ExportJsonWriterTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let large = String(repeating: "Привет 🌍 \"q\" \\ / ", count: 120_000)
        let writer = ExportJsonWriter(baseURL: directory)
        try writer.begin(about: "")
        writer.writeSection("empty", object: [String: Any]())
        writer.beginChats(about: "Чаты")
        writer.beginChat(name: "", type: "personal_chat", id: 0)
        writer.appendMessage(["id": 1, "text": ""])
        writer.appendMessage(["id": 2, "text": large])
        writer.endChat()
        let url = writer.finish()
        XCTAssertNil(writer.writeError)
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, large.utf8.count)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["about"] as? String, "")
        let chats = try XCTUnwrap(root["chats"] as? [String: Any])
        XCTAssertEqual(chats["about"] as? String, "Чаты")
        let list = try XCTUnwrap(chats["list"] as? [[String: Any]])
        let messages = try XCTUnwrap(list.first?["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["text"] as? String }, ["", large])
    }
}
