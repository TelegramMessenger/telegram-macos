import LoomCompiler
import LoomTelegram
@testable import InlineStickerLayer
import LoomCore
import LoomUI
import XCTest

final class StickerShimmerMaskTests: XCTestCase {
    func testStickerArtworkBlankMaskRoundsLikeLegacyAndKeepsThumbnailSilhouettes() throws {
        UITestBootstrap.install()
        installImageDecodeFixture()
        let suggestion = try LoomLayerHost(document: LoomCompiler.compile(
            #"StickerSuggestionCell(item: ["id": "sticker", "width": 48, "height": 48, "media": "frames:k:loop"], selected: false)"#,
            prelude: LoomPrelude.telegram, trust: .app), size: CGSize(width: 48, height: 48), trust: .app)
        try check(suggestion, id: "sticker.shimmer", size: CGSize(width: 40, height: 40), radius: 10, origin: CGPoint(x: 4, y: 4))
        let size = CGSize(width: 40, height: 40)
        func check(_ host: LoomLayerHost, id: String, size: CGSize, radius: CGFloat, origin: CGPoint = .zero) throws {
            let el = try XCTUnwrap(host.element(id: id))
            XCTAssertEqual(host.frame(of: el), CGRect(origin: origin, size: size))
            XCTAssertEqual(el.style.cornerRadius, radius)
        }
        func mask(_ host: LoomLayerHost) throws -> LoomPixelImage {
            guard case let .record(fields)? = host.value(of: "silhouette"), let name = fields["image"]?.asString else { throw NSError(domain: "mask", code: 1) }
            let images = try XCTUnwrap(host.images)
            XCTAssertTrue(images.handles(name))
            var image: LoomPixelImage?
            let req = images.loadImage(name, size: size, scale: 1) { loaded, _ in image = loaded }
            let deadline = Date().addingTimeInterval(2)
            while image == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            withExtendedLifetime(req) {}
            return try XCTUnwrap(image)
        }

        let blank = StickerShimmer(silhouette: true)
        blank.update(foregroundColor: .black, shimmeringColor: .white, data: nil, size: size, imageSize: size, cornerRadius: 10)
        let blankHost = try XCTUnwrap(blank.host)
        XCTAssertTrue(blankHost.element(id: "silhouette") == nil)
        try check(blankHost, id: "blank", size: size, radius: 10)
        blank.update(foregroundColor: .black, shimmeringColor: .white, data: nil, size: size, imageSize: size)
        try check(blankHost, id: "blank", size: size, radius: 4)

        let thumbnail = Data([0, 128, 203, 40, 128, 203, 40, 168, 203, 0, 168])
        let rounded = StickerShimmer(silhouette: true), inline = StickerShimmer(silhouette: true)
        rounded.update(foregroundColor: .black, shimmeringColor: .white, data: thumbnail, size: size, imageSize: size, cornerRadius: 10)
        inline.update(foregroundColor: .black, shimmeringColor: .white, data: thumbnail, size: size, imageSize: size)
        let rHost = try XCTUnwrap(rounded.host), iHost = try XCTUnwrap(inline.host)
        XCTAssertNil(rHost.element(id: "blank")); XCTAssertNotNil(rHost.element(id: "silhouette"))
        let s1 = try mask(rHost), s2 = try mask(iHost)
        let ink = ChatDecorationProbe.pixels(s1)
        XCTAssertEqual(ink[(s1.height / 40 * s1.width + 3 * s1.width / 40) * 4 + 3], 255)
        XCTAssertTrue(s1.width == s2.width && s1.height == s2.height && ink == ChatDecorationProbe.pixels(s2))

        let largeSize = CGSize(width: 72, height: 72)
        let large = StickerShimmer()
        large.update(backgroundColor: nil, data: nil, size: largeSize, imageSize: largeSize, cornerRadius: 10)
        try check(try XCTUnwrap(large.host), id: "sweep", size: largeSize, radius: 10)
    }
}
