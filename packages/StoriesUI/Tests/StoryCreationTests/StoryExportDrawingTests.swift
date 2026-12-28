import LoomAppKit
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import StoryCreation

final class StoryExportDrawingTests: XCTestCase {
    func testLinkChipDrawsOnlyInsideItsArea() throws {
        let link = StoryCreationLink(url: "https://telegram.org", title: "Telegram")
        let bytes = try XCTUnwrap(link.overlay(size: CGSize(width: 1080, height: 1920))?.pixels.map { [UInt8]($0.premultipliedRGBA) })
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * 1080 + x) * 4 + 3] }
        XCTAssertEqual(alpha(540, 960), 0)
        XCTAssertEqual(alpha(40, 1497), 0)
        XCTAssertGreaterThan(alpha(540, 1440), 0)
        XCTAssertGreaterThan(alpha(540, 1555), 0)
    }

    func testExportedPictureOverlayKeepsItsSize() throws {
        let link = StoryCreationLink(url: "https://telegram.org", title: String(repeating: "telegram.org/blog/", count: 12))
        let image = try XCTUnwrap(link.overlay(size: CGSize(width: 720, height: 1280)))
        XCTAssertEqual([image.width, image.height], [720, 1280])
    }

    func testAPhotoWithALinkIsTheSameOnTwoQueuesAtOnce() throws {
        let fill = Platform.current.pictures.color(PlatformColor(red: 0.2, green: 0.5, blue: 0.8))
        let photo = try XCTUnwrap(Platform.current.pictures.renderer(managesColor: true).image(fill, in: CGRect(x: 0, y: 0, width: 360, height: 640)))
        let drawn = Atomic<[(Int, Data?)]>(value: [])
        func draw(_ step: Int) -> Data? {
            var adjustments = StoryCreationDrafts.Adjustments()
            adjustments.link = step < 0 ? nil : StoryCreationLink(url: "https://telegram.org", title: "Telegram \(step)")
            return StoryCreationRendering.photo(photo, adjustments: adjustments)?.pixels(width: 360, height: 640, colorSpace: .sRGB)?.premultipliedRGBA
        }
        let done = expectation(description: "both queues are done")
        done.expectedFulfillmentCount = 2
        for name in ["moving", "resting"] {
            DispatchQueue(label: name).async {
                for step in 0 ..< 40 { let picture = draw(step); _ = drawn.modify { $0 + [(step, picture)] } }
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 60)
        let expected = (0 ..< 40).map(draw), plain = draw(-1)
        XCTAssertFalse(expected.contains(nil) || expected.contains(plain))
        XCTAssertEqual(drawn.with { $0.count }, 80)
        for (step, picture) in drawn.with({ $0 }) { XCTAssertEqual(picture, expected[step], "\(step)") }
    }
}
