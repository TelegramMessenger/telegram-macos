import Foundation
import TelegramMediaResources
#if os(Linux)
import PlatformTestSupport
#endif
import XCTest

final class SaveMediaDestinationTests: XCTestCase {
    private let manager = FileManager.default
    private let names = ["photo.jpg", "README", "Кэш 動画.tar.gz", String(repeating: "я", count: 125) + ".txt"]

    func testSaveAsLeavesNothingElseInTheFolder() throws {
        try checkSaveAs(in: manager.temporaryDirectory)
    }

    #if os(Linux)
    func testSaveAsReachesAFolderOutsideTheTemporaryVolume() throws {
        let volumes = try otherVolumes()
        try XCTSkipIf(volumes.isEmpty, "needs a second volume")
        for folder in volumes { try checkSaveAs(in: folder) }
    }

    func testSaveAsKeepsWhatItMayNotReplace() throws {
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString), source = folder.appendingPathComponent("source")
        let target = folder.appendingPathComponent("target"), linked = folder.appendingPathComponent("linked"), link = folder.appendingPathComponent("link")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? manager.removeItem(at: folder)
        }
        try Data("new".utf8).write(to: source)
        let unused = try SaveMediaDestination(url: target)
        try Data("meanwhile".utf8).write(to: target)
        XCTAssertThrowsError(try unused.copy(from: source.path))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "meanwhile")
        try Data("linked".utf8).write(to: linked)
        try manager.createSymbolicLink(at: link, withDestinationURL: linked)
        try SaveMediaDestination(url: link).copy(from: source.path)
        XCTAssertEqual(try [link, linked].map { try String(contentsOf: $0, encoding: .utf8) }, ["new", "linked"])
        try manager.createDirectory(at: folder.appendingPathComponent("folder/inner"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try SaveMediaDestination(url: folder.appendingPathComponent("folder")).copy(from: source.path))
        XCTAssertTrue(manager.fileExists(atPath: folder.appendingPathComponent("folder/inner").path))
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        if !manager.isWritableFile(atPath: folder.path) {
            for name in ["target", "unused"] { XCTAssertThrowsError(try SaveMediaDestination(url: folder.appendingPathComponent(name)).copy(from: source.path), name) }
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "meanwhile")
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), ["folder", "link", "linked", "source", "target"])
    }
    #endif

    private func checkSaveAs(in parent: URL) throws {
        let source = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString), folder = parent.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { for url in [source, folder] { try? manager.removeItem(at: url) } }
        for name in names {
            let url = folder.appendingPathComponent(name)
            for text in ["new", "replaced"] {
                try Data(text.utf8).write(to: source)
                XCTAssertNoThrow(try SaveMediaDestination(url: url).copy(from: source.path), "\(url.path) \(text)")
                XCTAssertEqual(try? String(contentsOf: url, encoding: .utf8), text, url.path)
                XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), [name], "\(url.path) \(text)")
                if !manager.fileExists(atPath: url.path) { try Data().write(to: url) }
            }
            XCTAssertThrowsError(try SaveMediaDestination(url: url).copy(from: source.path + ".missing"))
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), [name], url.path)
            for item in try manager.contentsOfDirectory(atPath: folder.path) { try manager.removeItem(at: folder.appendingPathComponent(item)) }
        }
    }
}
