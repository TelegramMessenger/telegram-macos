import Foundation
import Postbox
import SwiftSignalKit
import TelegramMediaResources
import XCTest

final class AlbumArtResourceTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func openedMediaBox() -> MediaBox {
        let box = MediaBox(basePath: directory.path, isMainProcess: true)
        for storage in [box.storageBox, box.cacheStorageBox] {
            let ready = expectation(description: "Temporary media index opened")
            let opening = storage.get(ids: []).start(completed: { ready.fulfill() })
            wait(for: [ready], timeout: 10)
            opening.dispose()
        }
        return box
    }

    func testACoverIsStoredWhateverTheSongIsCalled() throws {
        let box = openedMediaBox()
        let songs = [
            ("Believer", "Imagine Dragons"), ("Who Are You?", "The Who"), ("\"Heroes\"", "David Bowie"),
            ("Intro: Part 1", "AC/DC"), ("<3", "***"), ("One|Two\\Three", "Harry Connick Jr."),
        ]
        for (index, song) in songs.enumerated() {
            let id = ExternalMusicAlbumArtResource(title: song.0, performer: song.1, isThumbnail: false).id
            let cover = Data([UInt8(index)])
            box.storeResourceData(id, data: cover, synchronous: true)
            guard let path = box.completedResourceStoragePath(id: id) else {
                XCTFail("No cover for \(song.0)")
                continue
            }
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), cover, song.0)
        }
    }

    func testTheCacheKeyDiffersOnlyOnWindows() {
        let resource = ExternalMusicAlbumArtResource(title: "Who Are You?", performer: "AC/DC", isThumbnail: true)
        #if os(Windows)
        XCTAssertEqual(resource.id.stringRepresentation, "ext-album-art-thump-Who Are You_-AC_DC")
        #else
        XCTAssertEqual(resource.id.stringRepresentation, "ext-album-art-thump-Who Are You?-AC_DC")
        #endif
    }
}
