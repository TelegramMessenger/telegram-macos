import Foundation
import PlatformServices
import XCTest
@testable import StoryCreation

final class StoryMediaEditingTests: XCTestCase {
    private func makeTestImage(top: PlatformColor, bottom: PlatformColor, size: CGSize) throws -> PlatformImage {
        let gradient = Platform.current.pictures.linearGradient((top, bottom), from: CGPoint(x: 0, y: size.height), to: CGPoint(x: size.width, y: 0))
        return try XCTUnwrap(Platform.current.pictures.renderer(managesColor: true).image(gradient, in: CGRect(origin: .zero, size: size)))
    }

    func testMediaRangeIntersection() {
        let a = PlatformMediaRange(start: 2, duration: 8)
        let b = PlatformMediaRange(start: 5, end: 12)
        let overlap = a.intersection(b)
        XCTAssertEqual(overlap.start, 5, accuracy: 1e-9)
        XCTAssertEqual(overlap.duration, 5, accuracy: 1e-9)
        XCTAssertEqual(overlap.end, 10, accuracy: 1e-9)

        let disjoint = PlatformMediaRange(start: 20, duration: 4)
        XCTAssertEqual(a.intersection(disjoint).duration, 0, accuracy: 1e-9)
    }

    func testPhotoAndBlurredPreviewRenderingWithPlatformImage() throws {
        let size = CGSize(width: 270, height: 480)
        let source = try makeTestImage(
            top: PlatformColor(red: 0.9, green: 0.95, blue: 1, alpha: 1),
            bottom: PlatformColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1),
            size: size
        )
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.enhance = 0.2
        adjustments.link = StoryCreationLink(url: "https://telegram.org", title: "Telegram")
        let rendered = try XCTUnwrap(StoryCreationRendering.photo(source, adjustments: adjustments))
        XCTAssertEqual(rendered.width, 270)
        XCTAssertEqual(rendered.height, 480)

        let blurred = try XCTUnwrap(StoryCreationRendering.blurredPreview(source))
        XCTAssertGreaterThan(blurred.width, 0)
        XCTAssertGreaterThan(blurred.height, 0)
    }
}
