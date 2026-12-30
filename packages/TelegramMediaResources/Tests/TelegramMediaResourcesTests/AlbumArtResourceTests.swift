import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import XCTest

final class AlbumArtResourceTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync { try? FileManager.default.removeItem(at: directory) }
        super.tearDown()
    }

    private func openedResources() -> AccountManagerResources {
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        for storage in [manager.mediaBox.storageBox, manager.mediaBox.cacheStorageBox] {
            let ready = expectation(description: "Temporary media index opened")
            let opening = storage.get(ids: []).start(completed: { ready.fulfill() })
            wait(for: [ready], timeout: 10); opening.dispose()
        }
        return manager.resources
    }

    func testACoverIsStoredWhateverTheSongIsCalled() throws {
        let resources = openedResources()
        let songs = [
            ("Believer", "Imagine Dragons"), ("Who Are You?", "The Who"), ("\"Heroes\"", "David Bowie"),
            ("Intro: Part 1", "AC/DC"), ("<3", "***"), ("One|Two\\Three", "Harry Connick Jr."),
        ]
        for (index, song) in songs.enumerated() {
            let id = EngineMediaResource.Id(ExternalMusicAlbumArtResource(title: song.0, performer: song.1, isThumbnail: false).id)
            let cover = Data([UInt8(index)])
            resources.storeResourceData(id: id, data: cover, synchronous: true)
            guard let path = resources.completedResourceStoragePath(id: id) else {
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
