import Foundation
import LoomUI
import Postbox
import LoomAppKit; import Colors
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import XCTest
@testable import PreviewSenderUI

final class PreviewSenderBehaviorTests: XCTestCase {
    private func makeImage(id: Int64 = 1) -> TelegramMediaImage {
        TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id),
            representations: [],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
    }

    private func makeFile(
        id: Int64 = 1,
        mimeType: String = "application/octet-stream",
        resource: TelegramMediaResource = LocalFileMediaResource(fileId: 1),
        attributes: [TelegramMediaFileAttribute] = []
    ) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id),
            partialReference: nil,
            resource: resource,
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: mimeType,
            size: nil,
            attributes: attributes,
            alternativeRepresentations: []
        )
    }

    func testCanCollagesFromUrlCoversEmptyWebpMusicVoiceGifAndPhotos() {
        let attrs: (String, String, Bool, Bool) -> [TelegramMediaFileAttribute] = { mime, path, _, _ in
            if path.hasSuffix("voice.ogg") {
                return [.Audio(isVoice: true, duration: 3, title: nil, performer: nil, waveform: nil)]
            }
            if mime.hasPrefix("audio/") {
                return [.Audio(isVoice: false, duration: 120, title: "Song", performer: "Artist", waveform: nil)]
            }
            if path.hasSuffix("anim.mp4") {
                return [.Animated]
            }
            return []
        }
        let photoA = URL(fileURLWithPath: "/tmp/a.jpg"), photoB = URL(fileURLWithPath: "/tmp/b.png")
        let webp = URL(fileURLWithPath: "/tmp/sticker.webp")
        let songA = URL(fileURLWithPath: "/tmp/a.mp3"), songB = URL(fileURLWithPath: "/tmp/b.mp3")
        let voice = URL(fileURLWithPath: "/tmp/voice.ogg"), anim = URL(fileURLWithPath: "/tmp/anim.mp4")

        XCTAssertTrue(canCollagesFromUrl([songA, songB]))
        XCTAssertFalse(canCollagesFromUrl([songA, photoA]))
        XCTAssertTrue(canCollagesFromUrl([photoA, anim]))
        XCTAssertFalse(canCollagesFromUrl([], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([photoA], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([photoA, photoB], fileAttributes: attrs))
        XCTAssertFalse(canCollagesFromUrl([photoA, webp], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([songA, songB], fileAttributes: attrs))
        XCTAssertFalse(canCollagesFromUrl([songA, photoA], fileAttributes: attrs))
        XCTAssertFalse(canCollagesFromUrl([photoA, voice], fileAttributes: attrs))
        XCTAssertFalse(canCollagesFromUrl([photoA, anim], fileAttributes: attrs))
    }

    func testAttachmentEditsStateMachineAndInvalidation() throws {
        let edits = PreviewSenderAttachmentEdits()
        let urlA = URL(fileURLWithPath: "/tmp/a.jpg")
        let urlB = URL(fileURLWithPath: "/tmp/b.jpg")
        edits.update([urlA, urlB])
        let key = edits.key(urlA)
        let first = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        XCTAssertTrue(first.isActive)
        XCTAssertFalse(first.startRendering())
        XCTAssertFalse(first.isActive)
        XCTAssertFalse(first.commit())
        let second = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        XCTAssertTrue(second.commit())
        XCTAssertFalse(second.commit())
        XCTAssertTrue(second.startRendering())
        XCTAssertTrue(second.retryEditing())
        XCTAssertTrue(second.apply())
        XCTAssertFalse(second.apply())
        XCTAssertFalse(second.isActive)
        let third = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        let fourth = try XCTUnwrap(edits.begin(for: urlB, urls: [urlA, urlB]))
        XCTAssertFalse(third.isActive)
        XCTAssertFalse(third.cancel())
        XCTAssertTrue(fourth.cancel())
        XCTAssertFalse(fourth.cancel())
        XCTAssertEqual(key, edits.key(urlA))
        let removed = try XCTUnwrap(edits.begin(for: urlA, urls: [urlA, urlB]))
        edits.update([urlB])
        XCTAssertFalse(removed.isActive)
        XCTAssertFalse(removed.apply())
        edits.update([urlB, urlA])
        XCTAssertNotEqual(key, edits.key(urlA))
        edits.close()
        XCTAssertNil(edits.begin(for: urlB, urls: [urlB]))
    }

    func testPendingActionsCaptureInvalidateAndClose() {
        let actions = PreviewSenderPendingActions()
        let first = actions.capture()
        XCTAssertTrue(first())
        XCTAssertFalse(first())

        let tokenA = actions.captureToken()
        XCTAssertTrue(tokenA.isCurrent)
        let tokenB = actions.captureToken()
        XCTAssertFalse(tokenA.isCurrent)
        XCTAssertFalse(tokenA.take())
        XCTAssertTrue(tokenB.isCurrent)

        actions.invalidate()
        XCTAssertFalse(tokenB.isCurrent)
        XCTAssertFalse(tokenB.take())

        let tokenC = actions.captureToken()
        actions.close()
        XCTAssertTrue(actions.isClosed)
        XCTAssertFalse(tokenC.isCurrent)
        XCTAssertFalse(tokenC.take())
    }

    func testOnlyLocalNonRoundVideosOfferEditing() {
        UITestBootstrap.install()
        let photo = makeImage()
        let localVideo = makeFile(
            mimeType: "video/mp4",
            resource: LocalFileVideoMediaResource(randomId: 7, path: "/tmp/v.mp4"),
            attributes: [.Video(duration: 5, size: PixelDimensions(width: 640, height: 480), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        )
        let instantVideo = makeFile(
            mimeType: "video/mp4",
            resource: LocalFileVideoMediaResource(randomId: 8, path: "/tmp/round.mp4"),
            attributes: [.Video(duration: 5, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        )
        let remoteVideo = makeFile(
            mimeType: "video/mp4",
            attributes: [.Video(duration: 5, size: PixelDimensions(width: 640, height: 480), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        )
        XCTAssertFalse(canEditPreviewVideo(photo))
        XCTAssertTrue(canEditPreviewVideo(localVideo))
        XCTAssertFalse(canEditPreviewVideo(instantVideo))
        XCTAssertFalse(canEditPreviewVideo(remoteVideo))
    }
}
