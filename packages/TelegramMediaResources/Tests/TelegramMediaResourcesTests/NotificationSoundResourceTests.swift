import Foundation
import Postbox
import TelegramCore
import TelegramMediaResources
import XCTest

final class NotificationSoundResourceTests: XCTestCase {
    func testRestoresBundledTonesAfterDecoding() throws {
        let bundled = (0 ..< 12).map { PeerMessageSound.bundledModern(id: Int32($0)) }
            + (0 ..< 8).map { PeerMessageSound.bundledClassic(id: Int32($0)) }

        for sound in bundled {
            let data = try JSONEncoder().encode(sound)
            let decoded = try JSONDecoder().decode(PeerMessageSound.self, from: data)
            XCTAssertEqual(resolveBundledNotificationSound(decoded, savedSounds: []), sound)
        }
    }

    func testPreservesDefaultSilentAndCloudOnlyTones() {
        let sounds: [PeerMessageSound] = [.default, .none, .cloud(fileId: 1), defaultCloudPeerNotificationSound]
        for sound in sounds {
            XCTAssertEqual(resolveBundledNotificationSound(sound, savedSounds: []), sound)
        }
    }

    func testPreservesSavedCloudToneWithBundledEquivalent() throws {
        let data = try JSONEncoder().encode(PeerMessageSound.bundledModern(id: 6))
        let decoded = try JSONDecoder().decode(PeerMessageSound.self, from: data)
        guard case let .cloud(fileId) = decoded else {
            return XCTFail("Expected a cloud file ID for the stored bundled tone")
        }
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId),
            partialReference: nil,
            resource: LocalFileReferenceMediaResource(localFilePath: "/sample.m4a", randomId: 0),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "audio/mp4",
            size: nil,
            attributes: [],
            alternativeRepresentations: []
        )
        XCTAssertEqual(resolveBundledNotificationSound(decoded, savedSounds: [.init(file: file)]), decoded)
    }
}
