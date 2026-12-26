import AppKit
import LoomUI
import XCTest
@testable import AIAssistantUI

final class AIAssistantImageSourcesTests: XCTestCase {
    func testArtworkAndSidebarClaimsAndFallback() {
        let fallback = Fallback()
        for (source, name, unclaimed) in [
            (DictatorArtwork.images(fallback: fallback), "dictator:artwork", "dictator:artwork.other"),
            (AIAssistantSidebarSymbols().imageSource(fallback: fallback), "sidebar:symbol:invalid", "sidebar:symbol"),
        ] {
            XCTAssertTrue(source.handles(name))
            XCTAssertFalse(source.handles(unclaimed))
            XCTAssertFalse(source.appliesTransforms(name))
            XCTAssertTrue(source.handles("other"))
            XCTAssertEqual(source.contentIdentity("other"), fallback.contentIdentity("other"))
            XCTAssertTrue(source.loadImage("other", size: .zero, scale: 1, options: LoomImageOptions(radius: 5)) { _, _ in } === fallback.request)
        }
    }

    private final class Fallback: LoomImageSource {
        let request = LoomImageRequest {}
        func handles(_ name: String) -> Bool { name == "other" }
        func appliesTransforms(_ name: String) -> Bool { name == "other" }
        func contentIdentity(_ name: String) -> String { "changed" }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? { nil }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            XCTAssertEqual(options, LoomImageOptions(radius: 5))
            return request
        }
    }
}
