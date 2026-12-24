import SwiftSignalKit
import TelegramMediaResources
import XCTest
@testable import TelegramHelpers

final class ArchiverTests: XCTestCase {
    func testArchivedFilesUnzipToTheSameBytes() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("archiver-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("tg_temp_archive_1"), output = root.appendingPathComponent("output")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["text.txt": Data("Привет, archive".utf8), "large.bin": Data((0 ..< 200_000).map { UInt8(truncatingIfNeeded: $0 &* $0 >> 7) })]
        for (name, data) in files { try data.write(to: folder.appendingPathComponent(name)) }

        let source = ArchiveSource.resource(LocalFileArchiveMediaResource(randomId: .random(in: 1 ... .max), path: folder.path))
        let archiver = ArchiverContext(), finished = expectation(description: "archive")
        var progress: [Double] = [], archive: URL?
        let disposable = archiver.archive(source, startIfNeeded: true).start(next: { status in
            switch status {
            case let .progress(value): progress.append(value)
            case let .done(url): archive = url; finished.fulfill()
            case .fail: finished.fulfill()
            case .none, .waiting: break
            }
        })
        wait(for: [finished], timeout: 30)
        disposable.dispose()
        XCTAssertEqual(progress, progress.sorted())
        XCTAssertEqual(progress.last, 1)

        let zip = try XCTUnwrap(archive)
        defer { try? FileManager.default.removeItem(at: zip) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        #if os(Windows)
        let unzip = try Process.run(URL(fileURLWithPath: "C:\\Windows\\System32\\tar.exe"), arguments: ["-xf", zip.path, "-C", output.path])
        #else
        let unzip = try Process.run(URL(fileURLWithPath: "/usr/bin/unzip"), arguments: ["-q", zip.path, "-d", output.path])
        #endif
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path).sorted(), files.keys.sorted())
        for (name, data) in files { XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(name)), data, name) }
    }
}
