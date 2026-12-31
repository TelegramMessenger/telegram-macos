#if !canImport(AVFoundation)
import Foundation
import LoomCore
import PlatformServices
import PlatformTestSupport
import SwiftSignalKit
import XCTest
@testable import TelegramMedia

final class PortableAvatarFramesTests: XCTestCase {
    private func session() throws -> (session: PortableVideoEditSession, composition: AnyObject) {
        let films = StandInFilms()
        films.film = { _ in StandInPictures.contents() }
        films.onOpen = { _ in StandInPictures { index, _ in UInt8(40 + index * 8) } }
        let session = try XCTUnwrap(PortableVideoEditSession(url: URL(fileURLWithPath: "/fixture/film.mp4"), decoder: films, pictures: Platform.headless().pictures,
                                                             player: PortableMediaPlayer(surface: films.composed, open: { _, _, _, _ in nil })))
        return (session, try XCTUnwrap(session.composition(size: CGSize(width: 32, height: 16), transform: AffineTransform())))
    }

    private func light(_ image: LoomPixelImage) -> Int { Int(image.pixels[(image.height / 2) * image.bytesPerRow + (image.width / 2) * 4 + 1]) }

    private func shade(_ frame: Int) -> Int { Int((Double(40 + frame * 8 - 16) * 255 / 219).rounded()) }

    func testTheStripFillsFromTheFirstFrameToTheLast() throws {
        let film = try session()
        let strip = values(try XCTUnwrap(generatePlatformVideoScrubberThumbs(asset: film.session.nativeAsset, composition: film.composition, size: CGSize(width: 8, height: 8), count: 4)))
        XCTAssertGreaterThan(strip.count, 1)
        XCTAssertEqual(strip.map { $0.0.count }, strip.map { _ in 4 })
        XCTAssertEqual(strip.map { $0.1 }.filter { $0 }, [true])
        XCTAssertEqual(strip.last?.1, true)
        for (image, frame) in zip(try XCTUnwrap(strip.last).0, [0, 5, 10, 15]) {
            XCTAssertEqual(image.width, image.height * 2)
            XCTAssertEqual(light(image), shade(frame), accuracy: 2)
        }
    }

    func testThePreviewIsTheFrameAtItsTimeInBothSizes() throws {
        let film = try session()
        let preview = values(try XCTUnwrap(generatePlatformVideoAvatarPreview(asset: film.session.nativeAsset, composition: film.composition,
                                                                               highSize: CGSize(width: 100, height: 100), lowSize: CGSize(width: 4, height: 4), seconds: 1.25)))
        XCTAssertEqual(preview.count, 1)
        let high = try XCTUnwrap(preview.first?.0), low = try XCTUnwrap(preview.first?.1)
        XCTAssertEqual([high.width, high.height], [32, 16])
        XCTAssertEqual(low.width, low.height * 2)
        XCTAssertLessThan(low.width, high.width)
        XCTAssertEqual(light(high), shade(12), accuracy: 2)
        XCTAssertEqual(light(low), shade(12), accuracy: 2)
    }

    func testThereIsNoPictureAfterTheEndOrWithoutAPortableSession() throws {
        let film = try session()
        let late = values(try XCTUnwrap(generatePlatformVideoAvatarPreview(asset: film.session.nativeAsset, composition: film.composition,
                                                                            highSize: CGSize(width: 32, height: 16), lowSize: CGSize(width: 8, height: 8), seconds: 2)))
        XCTAssertNil(late.first?.0)
        XCTAssertNil(late.first?.1)
        XCTAssertNil(generatePlatformVideoScrubberThumbs(asset: self, composition: film.composition, size: CGSize(width: 8, height: 8), count: 4))
        XCTAssertNil(generatePlatformVideoAvatarPreview(asset: film.session.nativeAsset, composition: self, highSize: CGSize(width: 32, height: 16), lowSize: CGSize(width: 8, height: 8), seconds: 0))
    }
}
#endif
