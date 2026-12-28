import BoundedInflate
import SwiftSignalKit
import TelegramMediaResources
import XCTest
@testable import TelegramHelpers

final class ArchiverTests: XCTestCase {
    private let files = ["text.txt": Data("Привет, archive".utf8), "large.bin": Data((0 ..< 200_000).map { UInt8(truncatingIfNeeded: $0 &* $0 >> 7) })]
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("archiver-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func archiveFiles() throws -> URL {
        let folder = root.appendingPathComponent("tg_temp_archive_1"), zip = root.appendingPathComponent("archive.zip")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for (name, data) in files { try data.write(to: folder.appendingPathComponent(name)) }

        let source = ArchiveSource.resource(LocalFileArchiveMediaResource(randomId: .random(in: 1 ... .max), path: folder.path, isStagingDirectory: true))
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
        try FileManager.default.moveItem(at: XCTUnwrap(archive), to: zip)
        return zip
    }

    func testTheArchiveHoldsTheSameBytes() throws {
        let zip = try [UInt8](Data(contentsOf: archiveFiles()))
        func number(_ offset: Int, _ size: Int) -> Int {
            return zip[offset ..< offset + size].reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        var offset = 0, found: [String: Data] = [:]
        while number(offset, 4) == 0x0403_4b50 {
            let name = offset + 30, start = name + number(offset + 26, 2) + number(offset + 28, 2), end = start + number(offset + 18, 4)
            found[String(decoding: zip[name ..< name + number(offset + 26, 2)], as: UTF8.self)] = BoundedInflate.decompress(Data(zip[start ..< end]), format: .raw, maximumOutputSize: number(offset + 22, 4))
            offset = end
        }
        XCTAssertEqual(number(offset, 4), 0x0201_4b50)
        XCTAssertEqual(found, files)
    }

    func testArchivedFilesUnzipToTheSameBytes() throws {
        #if os(Windows)
        let program = "C:\\Windows\\System32\\tar.exe", arguments = ["-xf"], folder = "-C"
        #else
        let program = "/usr/bin/unzip", arguments = ["-q"], folder = "-d"
        #endif
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: program), "needs \(program)")
        let zip = try archiveFiles(), output = root.appendingPathComponent("output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let unzip = try Process.run(URL(fileURLWithPath: program), arguments: arguments + [zip.path, folder, output.path])
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path).sorted(), files.keys.sorted())
        for (name, data) in files { XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(name)), data, name) }
    }
}
