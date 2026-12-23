@testable import ClientSecurity
import Foundation
import XCTest

final class ClientEraserTests: XCTestCase {
    private let root = NSTemporaryDirectory() + "eraser-" + UUID().uuidString

    override func setUpWithError() throws {
        for folder in ["accounts-metadata/db", "account-1/postbox", "logs", "Holiday photos"] {
            try FileManager.default.createDirectory(atPath: root + "/" + folder, withIntermediateDirectories: true)
            try Data("data".utf8).write(to: URL(fileURLWithPath: root + "/" + folder + "/file"))
        }
        try Data("mine".utf8).write(to: URL(fileURLWithPath: root + "/notes.txt"))
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    private var names: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []) }

    func testNothingIsErasedWithoutARequest() throws {
        let before = names
        try ClientEraser.finish(root)
        XCTAssertEqual(names, before)
        try ClientEraser.finish(root + "/missing")
    }

    func testTheKeyIsGoneAtOnceAndTheRestAtTheNextStart() throws {
        let vault = try ClientVault(root: root, rounds: 2)
        try vault.enable("1234")
        _ = vault.unlock("wrong")
        try ClientEraser.begin(root)
        XCTAssertFalse(names.contains(ClientVault.keyName))
        XCTAssertTrue(names.contains("account-1"))
        try ClientEraser.finish(root)
        XCTAssertEqual(names, ["Holiday photos", "notes.txt"])
        let next = try ClientVault(root: root, rounds: 2)
        XCTAssertNil(next.passcode)
        XCTAssertNotEqual(next.key, vault.key)
        XCTAssertEqual(next.wait, 0)
    }

    func testAnUnfinishedEraseIsTriedAgain() throws {
        struct Busy: Error {}
        try ClientVault(root: root, rounds: 2).enable("1234")
        try ClientEraser.begin(root)
        var pauses = 0
        func remove(_ path: String) throws {
            if path.hasSuffix("account-1"), pauses < 4 { throw Busy() }
            try FileManager.default.removeItem(atPath: path)
        }
        XCTAssertThrowsError(try ClientEraser.finish(root, attempts: 3, remove: remove) { pauses += 1 })
        XCTAssertEqual(pauses, 2)
        XCTAssertTrue(names.isSuperset(of: ["account-1", ClientEraser.marker]))
        try ClientEraser.finish(root, attempts: 5, remove: remove) { pauses += 1 }
        XCTAssertEqual(pauses, 4)
        XCTAssertEqual(names, ["Holiday photos", "notes.txt"])
    }
}
