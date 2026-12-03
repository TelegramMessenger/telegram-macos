import XCTest
@testable import LocalAgent

final class LocalAgentCatalogRefreshTests: LocalAgentTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-\(UUID().uuidString)/Dictator.app/Contents/Resources")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        LocalAgentCatalog.reset()
    }

    override func tearDown() {
        LocalAgentCatalog.reset()
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
        super.tearDown()
    }

    private func write(_ names: [String], version: String, modified: Date) throws -> URL {
        let url = folder.appendingPathComponent("telegram-tools.json")
        let tools = names.map { ["name": $0, "rule": "confirm"] }
        try JSONSerialization.data(withJSONObject: ["tools": tools]).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        let info: NSDictionary = ["CFBundleVersion": version]
        info.write(to: folder.deletingLastPathComponent().appendingPathComponent("Info.plist"), atomically: true)
        return url
    }

    func testCatalogReloadsWhenDictatorUpdatesIt() throws {
        let url = try write(["first"], version: "1", modified: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(LocalAgentCatalog.refresh(now: 0, url: { url }).tools.map(\.name), ["first"])

        _ = try write(["first", "second"], version: "1", modified: Date(timeIntervalSince1970: 2000))
        XCTAssertEqual(LocalAgentCatalog.refresh(now: 10, url: { url }).tools.map(\.name), ["first"])
        XCTAssertEqual(LocalAgentCatalog.refresh(now: 10 + LocalAgentCatalog.recheckInterval, url: { url }).tools.map(\.name), ["first", "second"])

        _ = try write(["third"], version: "2", modified: Date(timeIntervalSince1970: 2000))
        XCTAssertEqual(LocalAgentCatalog.refresh(now: 100, url: { url }).tools.map(\.name), ["third"])
    }

    func testCatalogStaysWhenNothingChanged() throws {
        let url = try write(["first"], version: "1", modified: Date(timeIntervalSince1970: 1000))
        let first = LocalAgentCatalog.refresh(now: 0, url: { url })
        let second = LocalAgentCatalog.refresh(now: 100, url: { url })
        XCTAssertEqual(first.stamp, second.stamp)
        XCTAssertEqual(second.tools.map(\.name), ["first"])
    }

    func testCatalogAppearsAfterDictatorInstalls() throws {
        XCTAssertEqual(LocalAgentCatalog.refresh(now: 0, url: { nil }).tools.count, 0)
        let url = try write(["first"], version: "1", modified: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(LocalAgentCatalog.refresh(now: 5, url: { url }).tools.count, 0)
        XCTAssertEqual(LocalAgentCatalog.refresh(now: 40, url: { url }).tools.map(\.name), ["first"])
    }
}
