import Foundation
import LoomCore
import XCTest
@testable import PeerInfoUI

final class PeerInfoAvatarDropTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("avatar-drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, bytes: Int) throws -> String {
        let url = folder.appendingPathComponent(name)
        try Data(count: bytes).write(to: url)
        return url.path
    }

    func testTheFactsTellTheSizeAndWhetherTheFileImports() throws {
        let png = try file("a.png", bytes: 100), text = try file("a.txt", bytes: 7)
        guard case let .record(facts) = HeaderAvatarDrop.facts(paths: [png, text, folder.appendingPathComponent("gone.png").path], image: false),
              let files = facts["files"]?.asList else { return XCTFail("facts are a record with a list of files") }
        XCTAssertEqual(files.count, 3)
        func field(_ name: String) -> [Value?] { files.map { if case let .record(record) = $0 { record[name] } else { nil } } }
        XCTAssertEqual(field("size"), [.int(100), .int(7), .null])
        XCTAssertEqual(field("importable"), [.bool(true), .bool(false), .bool(false)])
        XCTAssertEqual(facts["image"], .bool(false))
        guard case let .record(none) = HeaderAvatarDrop.facts(paths: nil, image: true) else { return XCTFail("facts are a record") }
        XCTAssertEqual(none["files"], .null)
        XCTAssertEqual(none["image"], .bool(true))
    }
}
