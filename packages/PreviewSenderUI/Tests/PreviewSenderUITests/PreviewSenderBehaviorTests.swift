import Foundation
import FoundationUtils
import LoomUI
import PlatformServices; import LoomCore; import Colors
import TelegramCore
import TelegramMediaImages
import TelegramMediaResources
import TelegramTheme
import XCTest
@testable import PreviewSenderUI

final class PreviewSenderBehaviorTests: XCTestCase {
    private func makeImage(id: Int64 = 1, path: String? = nil) -> TelegramMediaImage {
        TelegramMediaImage(
            imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id),
            representations: path.map { [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1, height: 1), resource: LocalFileReferenceMediaResource(localFilePath: $0, randomId: id), progressiveSizes: [], immediateThumbnailData: nil)] } ?? [],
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
            fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id),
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
        XCTAssertTrue(EngineMedia.image(photo).previewImage === photo)
        XCTAssertTrue(EngineMedia.file(localVideo).previewFile === localVideo)
        XCTAssertFalse(canEditPreviewVideo(.image(photo)))
        XCTAssertTrue(canEditPreviewVideo(.file(localVideo)))
        XCTAssertFalse(canEditPreviewVideo(.file(instantVideo)))
        XCTAssertFalse(canEditPreviewVideo(.file(remoteVideo)))
    }

    func testAClosedWindowLeavesOnlyWhatWasSentAndTheFilesOfThePerson() throws {
        for isSent in [false, true] {
            let folder = "tg_image_\(UInt32.random(in: .min ... .max)).d", names = [UUID(), UUID(), UUID()].map { "tg_image_\($0.uuidString).jpeg" }
            let paths = (["", "/tg_image_4000000001.png", ".png"].map { folder + $0 } + ["tg_temp_archive_4000000001_1", "tg_image_4000000001.png", "tg_preview_1_4000000001.mp4"] + names).map { NSTemporaryDirectory() + $0 }
            let folders = [paths[0], paths[3]], archives = folders.map { EngineMedia.file(makeFile(resource: LocalFileArchiveMediaResource(randomId: 1, path: $0))) }
            for path in folders { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
            PendingVideoRenders.shared.add(path: paths[7], info: PendingVideoRenderInfo(duration: 1, dimensions: .zero, hasAudio: false, source: paths[5], frame: { nil }), rendering: .never())
            defer { for path in paths { try? FileManager.default.removeItem(atPath: path) } }
            let photos = paths[6...].map { EngineMedia.image(makeImage(path: $0)) }, copies = TemporaryCopies()
            for path in paths[1...2] + paths[4...] + [paths[3] + "/photo.png"] { try Data([1]).write(to: URL(fileURLWithPath: path)) }
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: paths[3])
            copies.add(Set(paths[...2] + paths[4...5]))
            for media in archives + photos[...1] { copies.add(media) }
            copies.close(keeping: isSent ? [photos[1]] : [])
            for photo in photos[1...] { copies.add(photo) }
            prepareQueue.sync {}
            TemporaryCopies.queue.sync {}
            XCTAssertEqual(paths.map(FileManager.default.fileExists), [true, true, true, false, false, isSent, false, isSent, false])
        }
    }
}
