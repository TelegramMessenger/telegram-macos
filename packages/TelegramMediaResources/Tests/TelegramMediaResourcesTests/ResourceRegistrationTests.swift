import Foundation
import Postbox
import TelegramCore
import TelegramMediaResources
import XCTest

final class ResourceRegistrationTests: XCTestCase {
    func testRegisteredResourcesDecodeAfterRepeatedRegistration() throws {
        registerTelegramMediaResources()
        registerTelegramMediaResources()

        let resources: [any TelegramMediaResource] = [
            VideoLibraryMediaResource(localIdentifier: "video", adjustments: nil),
            LocalFileVideoMediaResource(randomId: 1, path: "/sample.mov"),
            LocalFileGifMediaResource(randomId: 2, path: "/sample.gif"),
            LottieSoundMediaResource(randomId: 3, data: Data([1, 2, 3])),
            LocalFileArchiveMediaResource(randomId: 4, path: "/sample.zip"),
            ExternalMusicAlbumArtResource(title: "Title", performer: "Performer", isThumbnail: true),
            LocalBundleResource(name: "sample", ext: "png", resize: false),
        ]

        for resource in resources {
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(resource)
            let decoder = PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
            let decoded = try XCTUnwrap(decoder.decodeRootObject() as? any TelegramMediaResource)
            XCTAssertEqual(String(reflecting: type(of: decoded)), String(reflecting: type(of: resource)))
            XCTAssertEqual(decoded.id, resource.id)
        }
    }
}
