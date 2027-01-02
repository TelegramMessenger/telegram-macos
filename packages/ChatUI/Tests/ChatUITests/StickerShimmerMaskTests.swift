import LoomCompiler
import LoomTelegram
import LoomApp
import LoomUI
import XCTest

final class StickerShimmerMaskTests: XCTestCase {
    func testStickerSuggestionPlaceholderRoundsLikeLegacy() throws {
        UITestBootstrap.install()
        installImageDecodeFixture()
        let suggestion = try LoomLayerHost(document: LoomCompiler.compile(
            #"StickerSuggestionCell(item: ["id": "sticker", "width": 48, "height": 48, "media": "frames:k:loop"], selected: false)"#,
            prelude: LoomPrelude.telegram, trust: .app), size: CGSize(width: 48, height: 48), trust: .app)
        try check(suggestion, id: "sticker.shimmer", size: CGSize(width: 40, height: 40), radius: 10, origin: CGPoint(x: 4, y: 4))
        func check(_ host: LoomLayerHost, id: String, size: CGSize, radius: CGFloat, origin: CGPoint) throws {
            let el = try XCTUnwrap(host.element(id: id))
            XCTAssertEqual(host.frame(of: el), CGRect(origin: origin, size: size))
            XCTAssertEqual(el.style.cornerRadius, radius)
        }
    }
}
