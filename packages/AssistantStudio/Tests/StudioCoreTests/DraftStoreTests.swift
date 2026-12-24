import Foundation
import XCTest
#if os(Windows)
import WinSDK
#endif
@testable import StudioCore

final class DraftStoreTests: XCTestCase {
    private let id = "assistant.demo"
    private var base: URL!
    private var drafts: DraftStore!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("draft-store-tests-" + UUID().uuidString, isDirectory: true)
        drafts = DraftStore(root: base.appendingPathComponent("drafts", isDirectory: true))
        try FileManager.default.createDirectory(at: drafts.root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: base)
    }

    @discardableResult
    private func write(_ path: String, _ data: Data = Data("x".utf8)) throws -> URL {
        let url = drafts.folder(id).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func assertRefused(_ kind: String, _ message: String = "", line: UInt = #line, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), message, line: line) { XCTAssertEqual(($0 as? StudioError)?.kind, kind, message, line: line) }
    }

    func testOnlyDraftMembersAreRead() throws {
        let members = ["plugin.json", "documents/main.loom", "documents/a/b/c.loom", "l10n/en.json", "tests/main.test.loom", "tests/main.mock.json", "assets/pic.png"]
        for path in members { try write(path, Data(path.utf8)) }
        for path in ["notes.txt", ".hidden", "other/main.loom", "documents/readme.md", "documents/a/b/c/d.loom", "l10n/more/en.json", "assets/tool.sh", "documents/документ.loom"] {
            try write(path)
        }
        XCTAssertEqual(try drafts.files(id), Dictionary(uniqueKeysWithValues: members.map { ($0, Data($0.utf8)) }))
        XCTAssertTrue(drafts.exists(id))
        XCTAssertFalse(drafts.exists("assistant.missing"))
        assertRefused("missing") { _ = try drafts.files("assistant.missing") }
        assertRefused("denied") { _ = try drafts.files("../demo") }
    }

    func testMembersOverTheLimitsAreRefused() throws {
        let largest = Data((0 ..< DraftStore.maxFileBytes).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try write("documents/main.loom", largest)
        try write("documents/empty.loom", Data())
        XCTAssertEqual(try drafts.files(id), ["documents/main.loom": largest, "documents/empty.loom": Data()])
        try write("documents/main.loom", largest + [0])
        assertRefused("denied") { _ = try drafts.files(id) }
        try drafts.remove(id)
        for index in 0 ..< DraftStore.maxFiles { try write("documents/\(index).loom") }
        XCTAssertEqual(try drafts.files(id).count, DraftStore.maxFiles)
        let extra = try write("documents/extra.loom")
        assertRefused("denied") { _ = try drafts.files(id) }
        try FileManager.default.removeItem(at: extra)
        for index in 0 ..< DraftStore.maxFiles * 3 - 1 { try write("\(index).txt") }
        XCTAssertEqual(try drafts.files(id).count, DraftStore.maxFiles)
        try write("last.txt")
        assertRefused("budget") { _ = try drafts.files(id) }
    }

    func testTheMembersTogetherStayWithinTheTotal() throws {
        let asset = Data(count: DraftStore.maxAssetBytes), fitting = DraftStore.maxTotalBytes / asset.count
        for index in 0 ..< fitting { try write("assets/\(index).png", asset) }
        try write("assets/rest.png", Data(count: DraftStore.maxTotalBytes - fitting * asset.count))
        XCTAssertEqual(try drafts.files(id).values.reduce(0) { $0 + $1.count }, DraftStore.maxTotalBytes)
        try write("plugin.json")
        assertRefused("denied") { _ = try drafts.files(id) }
    }

    func testUnusualNamesAreStoredExactlyOrLeaveTheDraftAlone() throws {
        var files = ["assets/PIC.PNG": Data([1, 2]), "documents/a.b/a.b.loom": Data("a.b".utf8)]
        for _ in 0 ..< 2 {
            try drafts.replace(id, files: files)
            XCTAssertEqual(try drafts.files(id), files)
        }
        let part = String(repeating: "x", count: 60), long = "documents/\(part)/\(part)/\(part)xx.loom"
        XCTAssertEqual(long.utf8.count, 199)
        for path in [long] + ["con", "nul", "aux", "com1"].flatMap({ ["documents/\($0).loom", "documents/\($0)/main.loom"] }) {
            let next = [path: Data(path.utf8)]
            do {
                try drafts.replace(id, files: next)
                files = next
            } catch {
                #if !os(Windows)
                throw error
                #endif
            }
            XCTAssertEqual(try drafts.files(id), files, path)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: drafts.root.path), [id], path)
        }
        try drafts.remove(id)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: drafts.root.path), [])
    }

    #if os(Windows)
    func testFolderNamesThatWindowsWouldShortenAreRefused() throws {
        for path in ["documents/a./main.loom", "documents/a../main.loom", "documents/a/b./main.loom"] {
            assertRefused("denied", path) { try drafts.replace(id, files: [path: Data()]) }
            assertRefused("denied", path) { _ = try drafts.updated(id, files: [:], changes: [path: Data()]) }
        }
        XCTAssertFalse(drafts.exists(id))
    }
    #endif

    func testLinksDoNotLeadOutOfTheDraft() throws {
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside.appendingPathComponent("main.loom"))
        try write("plugin.json")
        for (name, target) in [("documents", outside), ("plugin.json", outside.appendingPathComponent("main.loom"))] {
            let link = drafts.folder(id).appendingPathComponent(name)
            try? FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            assertRefused("denied", name) { _ = try drafts.files(id) }
            try FileManager.default.removeItem(at: link)
        }
        let secret = outside.appendingPathComponent("main.loom"), second = drafts.folder(id).appendingPathComponent("plugin.json")
        #if os(Windows)
        XCTAssertTrue(CreateHardLinkW(Array(second.path.utf16) + [0], Array(secret.path.utf16) + [0], nil))
        #else
        try FileManager.default.linkItem(at: secret, to: second)
        #endif
        assertRefused("denied") { _ = try drafts.files(id) }
        let alias = base.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: drafts.root)
        let aliased = DraftStore(root: alias)
        assertRefused("denied") { _ = try aliased.files(id) }
        assertRefused("denied") { try aliased.replace(id, files: ["plugin.json": Data()]) }
        XCTAssertEqual(try Data(contentsOf: outside.appendingPathComponent("main.loom")), Data("secret".utf8))
    }

    func testAnythingButAFolderIsNotADraft() throws {
        try Data("file".utf8).write(to: drafts.folder(id))
        XCTAssertTrue(drafts.exists(id))
        assertRefused("missing") { _ = try drafts.files(id) }
        assertRefused("denied") { try drafts.replace(id, files: ["plugin.json": Data()]) }
        XCTAssertEqual(try Data(contentsOf: drafts.folder(id)), Data("file".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: drafts.root.path), [id])
        try drafts.remove(id)
        try FileManager.default.createSymbolicLink(at: drafts.folder(id), withDestinationURL: base.appendingPathComponent("nowhere"))
        XCTAssertTrue(drafts.exists(id))
        assertRefused("missing") { _ = try drafts.files(id) }
        assertRefused("denied") { try drafts.replace(id, files: ["plugin.json": Data()]) }
        try drafts.remove(id)
        XCTAssertFalse(drafts.exists(id))
        let absent = DraftStore(root: base.appendingPathComponent("absent", isDirectory: true))
        assertRefused("denied") { _ = try absent.files(id) }
        assertRefused("denied") { try absent.replace(id, files: ["plugin.json": Data()]) }
    }
}
