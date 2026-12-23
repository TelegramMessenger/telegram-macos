@testable import ClientApp
import Foundation
import XCTest

final class ClientDocumentTests: XCTestCase {
    func testTheLoomOfTheClientReadsEveryPage() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/fixtures").standardized
        let documents = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "loom" }
        let text = try documents.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        let pages = documents.filter { !text.contains("\"./\($0.lastPathComponent)\"") }
        XCTAssertTrue(pages.contains { $0.lastPathComponent == "auth.password.loom" })
        for page in pages { XCTAssertNoThrow(try Screen(Options([page.path])), page.lastPathComponent) }
    }
}
