import Foundation
import XCTest

class FolderTestCase: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func makeSymbolicLink(at link: URL, to target: URL) throws {
        do { try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target) } catch {
            #if os(Windows)
            throw XCTSkip("Creating symbolic links is unavailable on this host")
            #else
            throw error
            #endif
        }
    }

    @discardableResult func writeFile(_ name: String, _ bytes: [UInt8] = []) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
        return url
    }
}
