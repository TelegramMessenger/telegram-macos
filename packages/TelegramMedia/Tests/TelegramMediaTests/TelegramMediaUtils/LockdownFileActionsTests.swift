import Foundation
import XCTest
import Postbox
import TelegramCore
import TelegramTheme
@testable import LockdownMode
@testable import TelegramMedia

final class LockdownFileActionsTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        setMimeTypesFileURL(root.appendingPathComponent("Resources/data/mime-types.txt"))
    }
    private func file(name: String, mimeType: String = "application/octet-stream") -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: 9001), partialReference: nil, resource: LocalFileMediaResource(fileId: 9001), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    }

    private func withRule(_ rule: LockdownMode.Rule, body: () throws -> Void) rethrows {
        let suite = "LockdownFileActionsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        defer {
            LockdownMode.defaults = previous
            defaults.removePersistentDomain(forName: suite)
        }
        LockdownMode.isEnabled = true
        LockdownMode.setRule(rule, for: .riskyFiles)
        try body()
    }

    func testNeverRefusesDownloadedRiskyFileCopy() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("already downloaded".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        withRule(.never) {
            XCTAssertNil(lockdownFileTemporaryCopy(file(name: "attachment.sh"), path: source.path, fileName: "attachment.sh"))
        }
    }

    func testNeverStillAllowsOrdinaryDownloadedFileCopy() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let expected = Data("ordinary attachment".utf8)
        try expected.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        try withRule(.never) {
            let copy = try XCTUnwrap(lockdownFileTemporaryCopy(file(name: "attachment.txt", mimeType: "text/plain"), path: source.path, fileName: "attachment.txt"))
            defer { try? FileManager.default.removeItem(atPath: copy) }
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: copy)), expected)
        }
    }

    func testDefaultRuleDoesNotGateNewFileActions() {
        withRule(.ask) {
            let risky = file(name: "attachment.sh")
            XCTAssertEqual(lockdownFileRule(risky, scope: .baseline), .ask)
            XCTAssertEqual(lockdownFileRule(risky, scope: .extended), .allow)
        }
    }

    func testOffDoesNotGateEitherFileScope() {
        withRule(.never) {
            LockdownMode.isEnabled = false
            let risky = file(name: "attachment.sh")
            XCTAssertEqual(lockdownFileRule(risky, scope: .baseline), .allow)
            XCTAssertEqual(lockdownFileRule(risky, scope: .extended), .allow)
        }
    }

    func testRiskyMIMETypeCannotHideBehindOrdinaryName() {
        withRule(.never) {
            XCTAssertEqual(lockdownFileRule(file(name: "attachment.txt", mimeType: "text/html")), .never)
            XCTAssertEqual(lockdownFileRule(file(name: "attachment.SVG", mimeType: "image/svg+xml")), .never)
            XCTAssertEqual(lockdownFileRule(file(name: "attachment.txt", mimeType: "text/plain")), .allow)
        }
    }
}
