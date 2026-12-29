import AccountTestSupport
import Foundation
import LoomUI
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import GalleryPlayer
@testable import GalleryUI

final class GalleryNativePlayerTests: XCTestCase {
    func testBothPlayersPublishBufferingAndLayOutTheirNativeView() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let engine = TelegramEngine(account: try OfflineAccount.open(at: path.path).account)
        let resource = LocalFileMediaResource(fileId: 1, size: 128)
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 128, attributes: [], alternativeRepresentations: [])
        let reference = FileMediaReference.standalone(media: file)
        let players: [UniversalVideoContentView] = [
            NativeMediaPlayer(engine: engine, reference: reference),
            NativeMediaPlayer(engine: engine, reference: reference, chunked: true, preventsCapture: true),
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
            video.setCurrentScrubblingState(.waitingForData, live: true)
            let preview = try XCTUnwrap(video.subviews.compactMap { $0 as? LoomPresentationHost }.first?.layer)
            for isInFullScreen in [true, false] {
                video.set(isInFullScreen: isInFullScreen)
                XCTAssertEqual(preview.contentsGravity, isInFullScreen ? .resizeAspect : .resize)
            }
            video.rotation = GalleryVideoRotation(degrees: 90)
            XCTAssertEqual(player.view.frameCenterRotation, 90)
            XCTAssertEqual(player.view.surface.bounds.size, CGSize(width: 180, height: 101))
        }
        let settled = expectation(description: "Finished writing the temporary storage")
        let postbox = engine.account.postbox, media = postbox.mediaBox
        let opening = combineLatest(postbox.transaction { _ in }, media.storageBox.totalSize(), media.cacheStorageBox.totalSize())
        let writes = (opening |> take(1)).start(completed: { settled.fulfill() })
        wait(for: [settled], timeout: 15)
        writes.dispose()
    }
}
