import Foundation
import LoomUI
import Postbox
import PlatformServices; import LoomCore; import Colors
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
        setMimeTypesFileURL(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Resources/data/mime-types.txt").standardizedFileURL)
        defer { setMimeTypesFileURL(nil) }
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
        let photoA = URL(fileURLWithPath: "/tmp/a.jpg")
        let photoB = URL(fileURLWithPath: "/tmp/b.png")
        let webp = URL(fileURLWithPath: "/tmp/c.webp")
        let songA = URL(fileURLWithPath: "/tmp/a.mp3")
        let songB = URL(fileURLWithPath: "/tmp/b.mp3")
        let voice = URL(fileURLWithPath: "/tmp/voice.ogg")
        let anim = URL(fileURLWithPath: "/tmp/anim.mp4")

        XCTAssertFalse(canCollagesFromUrl([], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([photoA], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([photoA, photoB], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([photoA, webp], fileAttributes: attrs))
        XCTAssertTrue(canCollagesFromUrl([songA, songB], fileAttributes: attrs))
        XCTAssertFalse(canCollagesFromUrl([songA, photoA], fileAttributes: attrs))
        XCTAssertFalse(canCollagesFromUrl([photoA, voice], fileAttributes: attrs))
        XCTAssertFalse(canCollagesFromUrl([photoA, anim], fileAttributes: attrs))
    }

    func testAPictureOnAShareIsReadFromThatShare() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), share = "//localhost/" + file.path.replacingOccurrences(of: ":", with: "$")
        try Data("picture".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTSkipUnless(FileManager.default.fileExists(atPath: share), "this computer has no administrative share")
        let shown = originalPicture(URL(fileURLWithPath: share), size: CGSize(width: 640, height: 480))
        let resource = try XCTUnwrap(shown.representations.first?.resource as? LocalFileReferenceMediaResource)
        XCTAssertEqual(FileManager.default.contents(atPath: resource.localFilePath), Data("picture".utf8), resource.localFilePath)
    }

    func testOnlyLocalNonRoundVideosOfferEditing() {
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
