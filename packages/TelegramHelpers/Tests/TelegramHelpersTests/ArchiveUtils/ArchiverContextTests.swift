import Foundation
import SwiftSignalKit
import TelegramMediaResources
import XCTest
@testable import TelegramHelpers

final class ArchiverContextTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private var context = ArchiverContext()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tg_temp_archive_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        context = ArchiverContext()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func source(_ id: Int64) throws -> ArchiveSource {
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("file"))
        return .resource(LocalFileArchiveMediaResource(randomId: id, path: root.path))
    }

    private func finish(_ source: ArchiveSource) -> ArchiveStatus? {
        let finished = DispatchSemaphore(value: 0)
        var last: ArchiveStatus?
        let disposable = context.archive(source, startIfNeeded: true).start(next: { status in
            switch status {
            case .done, .fail:
                last = status
                finished.signal()
            default:
                break
            }
        })
        defer { disposable.dispose() }
        return finished.wait(timeout: .now() + 20) == .success ? last : nil
    }

    func testAnArchiveOfNothingEndsWithAFailure() {
        let source = ArchiveSource.resource(LocalFileArchiveMediaResource(randomId: 1, path: root.path))
        XCTAssertEqual(finish(source), .fail(.zipFail))
    }

    func testARemoveWithoutARunDoesNotCancelTheNextRun() throws {
        let source = try source(2)
        context.remove(source)
        guard case let .done(url)? = finish(source) else { return XCTFail("the archive did not finish") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try? FileManager.default.removeItem(at: url)
    }

    func testTwoRunsOfOneSourceWriteTwoFiles() throws {
        let source = try source(3)
        guard case let .done(first)? = finish(source) else { return XCTFail("the first archive did not finish") }
        context.remove(source)
        guard case let .done(second)? = finish(source) else { return XCTFail("the second archive did not finish") }
        XCTAssertNotEqual(first, second)
        for url in [first, second] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            try? FileManager.default.removeItem(at: url)
        }
    }
}
