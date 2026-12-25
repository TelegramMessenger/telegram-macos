import Foundation
import TelegramCore
import TelegramMedia
import XCTest
@testable import GalleryPlayer

final class GalleryPlayerTests: GalleryPlayerTestCase {
    private func player(_ file: TelegramMediaFile, isProtected: Bool = false) -> UniversalVideoContentView {
        makeGalleryPlayer(engine: engine, reference: .standalone(media: file), isProtected: isProtected)
    }

    func testTheFileChoosesItsPlayer() {
        XCTAssertTrue(player(adaptiveFile()).isAdaptive)
        for codec in [nil, "av1", "av01"] {
            XCTAssertTrue(player(file(2, codec: codec)) is ChunkedNativeMediaPlayer)
        }
        let plain = player(file(3))
        XCTAssertTrue(plain is NativeMediaPlayer)
        XCTAssertFalse(plain.isAdaptive)
        XCTAssertNil(plain.videoQualityState())
        XCTAssertEqual(plain.duration, 10)
    }

    func testAProtectedVideoIsHiddenFromCapture() {
        for file in [adaptiveFile(), file(2, codec: "av1"), file(3)] {
            XCTAssertTrue(player(file, isProtected: true).view.preventsCapture)
            XCTAssertFalse(player(file).view.preventsCapture)
        }
    }

    func testAnAdaptiveVideoKeepsItsColors() throws {
        let params = try XCTUnwrap(Mirror(reflecting: player(adaptiveFile())).descendant("player", "mediaDataReaderParams") as? ChunkMediaPlayerV2.MediaDataReaderParams)
        XCTAssertFalse(params.appliesContentFilter)
    }
}
