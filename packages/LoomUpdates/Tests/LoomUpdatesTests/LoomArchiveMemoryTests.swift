import Foundation
import XCTest
@testable import LoomUpdates

final class LoomArchiveMemoryTests: XCTestCase {
    func testMappedArchiveRead() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["LOOM_ARCHIVE_BENCH"] else {
            throw XCTSkip("Set LOOM_ARCHIVE_BENCH to a packed update or sources archive")
        }
        let archive = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        let kind: LoomUpdateArchive.Kind = environment["LOOM_ARCHIVE_SOURCES"] == "1" ? .sources : .update
        let selection: Set<String>? = environment["LOOM_ARCHIVE_MANIFEST"] == "1" ? [LoomUpdateArchive.manifestName] : nil
        let runs = max(1, Int(environment["LOOM_ARCHIVE_RUNS"] ?? "") ?? 1)
        var digest: UInt64 = 14695981039346656037
        var count = 0
        var byteCount = 0
        for run in 0 ..< runs {
            let files = try LoomUpdateArchive.files(archive, only: selection, kind: kind)
            if run == 0 {
                count = files.count
                for name in files.keys.sorted() {
                    let data = try XCTUnwrap(files[name])
                    byteCount += data.count
                    for byte in name.utf8 { digest = (digest ^ UInt64(byte)) &* 1099511628211 }
                    for byte in data { digest = (digest ^ UInt64(byte)) &* 1099511628211 }
                }
                XCTAssertNotNil(files[LoomUpdateArchive.manifestName])
            } else {
                XCTAssertEqual(files.count, count)
            }
        }
        print("archiveBytes=\(archive.count) members=\(count) outputBytes=\(byteCount) digest=\(digest) runs=\(runs)")
    }
}
