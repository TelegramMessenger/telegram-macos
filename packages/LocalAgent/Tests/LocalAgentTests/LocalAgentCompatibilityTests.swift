import XCTest
@testable import LocalAgent

final class LocalAgentCompatibilityTests: LocalAgentTestCase {
    func testJSONRoundTripPreservesPathsAndPrettyExports() throws {
        let object = ["url": "https://example.com/a/b", "path": "C:\\folder\\file", "text": "one/two\nтри"]
        for options in [LocalAgentCompatibility.jsonWritingOptions, LocalAgentCompatibility.jsonWritingOptions.union(.prettyPrinted)] {
            let data = try JSONSerialization.data(withJSONObject: object, options: options)
            XCTAssertEqual(try JSONSerialization.jsonObject(with: data) as? [String: String], object)
            if #available(macOS 10.15, *) {
                XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("https://example.com/a/b"))
            }
        }
    }

    func testFilePreviewsUseTheExpectedMIMETypes() {
        for (name, mimeType) in [("photo.png", "image/png"), ("photo.jpg", "image/jpeg"), ("report.pdf", "application/pdf"), ("clip.mp4", "video/mp4"), ("file.unknown-t00055", "application/octet-stream"), ("README", "application/octet-stream")] {
            XCTAssertEqual(LocalAgentCompatibility.mimeType(for: name), mimeType, name)
        }
    }

    func testAuditAppendReloadAndExportPreserveRecords() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("audit.log")
        let log = AIAgentAuditLog(url: url)
        let entries = (0 ..< 3).map { index in
            AIAgentAuditEntry(date: Date(timeIntervalSince1970: Double(index)), action: "read", chat: "5", detail: "https://example.com/\(index)/тест", chatKey: nil, agent: nil, source: "test", outcome: .done, error: nil)
        }
        for entry in entries {
            log.append(entry)
        }
        XCTAssertEqual(AIAgentAuditLog(url: url).all, entries)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, entries.count)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try lines.map { try decoder.decode(AIAgentAuditEntry.self, from: Data($0.utf8)) }, entries)
    }

    func testALogClearedByDictatorStaysClearedWhenTelegramWritesAndTrims() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("audit.log")
        let log = AIAgentAuditLog(url: url, trimSize: 1000, keep: 3)
        let entries = (0 ..< 20).map { index in
            AIAgentAuditEntry(date: Date(timeIntervalSince1970: Double(index)), action: "send_message", chat: "\(index)", detail: "Привет, это сообщение", chatKey: nil, agent: index, source: "test", outcome: .done, error: nil)
        }
        for entry in entries {
            log.append(entry)
            let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
            XCTAssertLessThanOrEqual(size, 1000 + 300)
        }
        let agents = log.all.compactMap(\.agent)
        XCTAssertFalse(agents.isEmpty)
        XCTAssertLessThan(agents.count, 20, "older entries were trimmed")
        XCTAssertEqual(agents, Array((20 - agents.count) ..< 20), "the newest entries stay, in order")
        XCTAssertTrue(log.all.allSatisfy { $0.chat == nil && $0.detail == nil })
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        try Data().write(to: url, options: .atomic)
        log.append(entries[0])
        XCTAssertEqual(AIAgentAuditLog(url: url).all.compactMap(\.agent), [0], "nothing cleared comes back")
        try FileManager.default.removeItem(at: url)
        log.append(entries[1])
        XCTAssertEqual(AIAgentAuditLog(url: url).all.compactMap(\.agent), [1])
    }
}
