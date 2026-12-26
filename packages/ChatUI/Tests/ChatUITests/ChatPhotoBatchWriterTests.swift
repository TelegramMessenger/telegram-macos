@testable import ChatUI
import Foundation
import XCTest

final class ChatPhotoBatchWriterTests: XCTestCase {
    private let manager = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var folder: URL { root.appendingPathComponent("saved") }

    override func setUpWithError() throws {
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try manager.removeItem(at: root)
    }

    private func photos(_ names: [String]) throws -> [ChatPhotoBatchWriter.File] {
        try names.enumerated().map { index, name in
            let source = root.appendingPathComponent("\(index)")
            try Data("photo \(index)".utf8).write(to: source)
            return ChatPhotoBatchWriter.File(source: source, name: name)
        }
    }

    private func saved() throws -> [String: String] {
        try manager.contentsOfDirectory(atPath: folder.path).reduce(into: [:]) { $0[$1] = try String(contentsOf: folder.appendingPathComponent($1), encoding: .utf8) }
    }

    func testPhotosKeepWhatIsInTheFolderAndLeaveNothingElse() throws {
        try Data("kept".utf8).write(to: folder.appendingPathComponent("a.jpg"))
        let urls = try ChatPhotoBatchWriter.copy(photos(["a.jpg", "a.jpg", "b.jpg"]), to: folder)
        XCTAssertEqual(urls.map(\.lastPathComponent), ["a (1).jpg", "a (2).jpg", "b.jpg"])
        XCTAssertEqual(try saved(), ["a.jpg": "kept", "a (1).jpg": "photo 0", "a (2).jpg": "photo 1", "b.jpg": "photo 2"])
    }

    func testAPhotoThatCanNotBeSavedTakesTheOthersBack() throws {
        try Data("kept".utf8).write(to: folder.appendingPathComponent("a.jpg"))
        XCTAssertThrowsError(try ChatPhotoBatchWriter.copy(photos(["a.jpg", "b.jpg", String(repeating: "c", count: 300)]), to: folder))
        XCTAssertEqual(try saved(), ["a.jpg": "kept"])
    }

    func testAPhotoThatAnotherReaderHoldsForAMomentIsSavedWithTheOthers() throws {
        var reader: FileHandle?
        let urls = try ChatPhotoBatchWriter.copy(photos(["a.jpg", "b.jpg", "c.jpg"]), to: folder) {
            guard reader == nil, let staging = try? self.manager.contentsOfDirectory(atPath: self.folder.path).first(where: { $0.hasPrefix(".") }),
                  let opened = FileHandle(forReadingAtPath: self.folder.path + "/\(staging)/2") else { return false }
            reader = opened
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { try? opened.close() }
            return false
        }
        XCTAssertNotNil(reader)
        XCTAssertEqual(urls.map(\.lastPathComponent), ["a.jpg", "b.jpg", "c.jpg"])
        XCTAssertEqual(try saved(), ["a.jpg": "photo 0", "b.jpg": "photo 1", "c.jpg": "photo 2"])
    }
}
