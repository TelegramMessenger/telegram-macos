import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import GalleryPlayer
@testable import GalleryUI

final class GalleryNativePlayerTests: XCTestCase {
    func testBothPlayersPublishBufferingAndLayOutTheirNativeView() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        initializeAccountManagement()
        let key = try XCTUnwrap(ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32)))
        let salt = try XCTUnwrap(ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16)))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: key, salt: salt)
        let opened = expectation(description: "Opened temporary storage")
        var storage: Postbox?
        let setup = (openPostbox(basePath: path.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> deliverOnMainQueue).start(next: { result in
                if case let .postbox(postbox) = result {
                    storage = postbox
                    opened.fulfill()
                }
            })
        wait(for: [opened], timeout: 15)
        setup.dispose()
        let postbox = try XCTUnwrap(storage)
        let resource = LocalFileMediaResource(fileId: 1, size: 128)
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 128, attributes: [], alternativeRepresentations: [])
        let reference = FileMediaReference.standalone(media: file)
        let players: [UniversalVideoContentView] = [
            NativeMediaPlayer(postbox: postbox, reference: reference),
            NativeMediaPlayer(postbox: postbox, reference: reference, chunked: true, preventsCapture: true),
        ]
        for player in players {
            let buffering = expectation(description: "Buffering \(type(of: player))")
            let ranges = (player.bufferingStatus |> take(1)).start(next: { status in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(status?.1, 128)
                XCTAssertEqual(status?.0.ranges.isEmpty, true)
                buffering.fulfill()
            })
            wait(for: [buffering], timeout: 3)
            ranges.dispose()
            XCTAssertEqual(player.duration, 0)
            XCTAssertNil(player.videoQualityState())
            let video = SVideoView(frame: CGRect(x: 0, y: 0, width: 200, height: 140), mediaPlayer: player)
            video.layout()
            XCTAssertTrue(player.view.superview === video)
            XCTAssertEqual(player.view.frame, video.bounds)
            video.frame.size = CGSize(width: 320, height: 180)
            video.layout()
            XCTAssertEqual(player.view.frame, video.bounds)
            XCTAssertEqual(player.view.surface.bounds.size, video.bounds.size)
            video.rotation = GalleryVideoRotation(degrees: 90)
            XCTAssertEqual(player.view.frameCenterRotation, 90)
            XCTAssertEqual(player.view.surface.bounds.size, CGSize(width: 180, height: 101))
        }
        let settled = expectation(description: "Finished writing the temporary storage")
        let media = postbox.mediaBox
        let opening = combineLatest(postbox.transaction { _ in }, media.storageBox.totalSize(), media.cacheStorageBox.totalSize())
        let writes = (opening |> take(1)).start(completed: { settled.fulfill() })
        wait(for: [settled], timeout: 15)
        writes.dispose()
    }
}
