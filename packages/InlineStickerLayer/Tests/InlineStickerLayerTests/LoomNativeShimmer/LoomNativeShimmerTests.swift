import ColorPalette
import Colors
import Foundation
import InputDataUI
import LoomUI
import PlatformServices
import LoomCore
import TelegramTheme
import XCTest
@testable import InlineStickerLayer

final class LoomNativeShimmerTests: XCTestCase {
    private func field(_ value: Value?, _ name: String) -> Value? {
        guard case let .record(fields)? = value else { return nil }
        return fields[name]
    }

    func testTheLayersFollowTheThemeOfTheApp() {
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 16, height: 16)) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in
            telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false), animated: false)
        }, liteMode: { .standart }, darkAppearance: { theme }))
        var app = LoomTheme.dark
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { preconditionFailure() }, loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: app, localize: { $0 }) } }))
        let layer = StickerShimmer(), size = CGSize(width: 60, height: 40)
        XCTAssertEqual(layer.host?.theme.isDark, true)
        app = .light
        layer.update(backgroundColor: nil, data: nil, size: size, imageSize: size)
        XCTAssertEqual(layer.host?.theme.isDark, false)
    }

    func testShimmerLayerHandsTheSweepAreaToTheDocument() throws {
        let layer = StickerShimmer()
        let size = CGSize(width: 60, height: 40)
        layer.update(backgroundColor: nil, data: nil, size: size, imageSize: size)
        layer.updateAbsoluteRect(CGRect(x: 20, y: 0, width: 60, height: 40), within: CGSize(width: 200, height: 100))
        let host = try XCTUnwrap(layer.host)
        let shimmer = host.value(of: "shimmer")
        XCTAssertEqual(field(shimmer, "area")?.asList?.first?.asDouble, 200)
        XCTAssertEqual(field(shimmer, "at")?.asList?.first?.asDouble, 20)
        XCTAssertEqual(field(shimmer, "background")?.text, "")
        XCTAssertEqual(field(shimmer, "silhouette")?.text, "")
        XCTAssertEqual(host.layer.bounds.size, size)
    }

    func testAGiftPlaceholderAsksTheDocumentForTheGiftSweep() throws {
        let layer = StickerShimmer()
        let size = CGSize(width: 72, height: 64)
        let thumbnail = Data([0, 128, 203, 40, 128, 203, 40, 168, 203, 0, 168])
        layer.update(backgroundColor: nil, data: thumbnail, size: size, imageSize: CGSize(width: 512, height: 512), gift: true)
        let host = try XCTUnwrap(layer.host)
        XCTAssertEqual(field(host.value(of: "shimmer"), "gift"), .bool(true))
        XCTAssertNotEqual(field(host.value(of: "shimmer"), "silhouette")?.text, "")
        XCTAssertEqual(host.layer.bounds.size, size)
        layer.update(backgroundColor: nil, data: nil, size: size, imageSize: size)
        XCTAssertEqual(field(host.value(of: "shimmer"), "gift"), .bool(false))
    }

    func testFadeOutKeepsThePlaceholderUntilTheDocumentSaysItIsGone() throws {
        let parent = SimpleLayer()
        var placeholder: StickerShimmer? = StickerShimmer()
        let size = CGSize(width: 60, height: 40)
        placeholder?.update(backgroundColor: nil, data: nil, size: size, imageSize: size)
        placeholder?.place(in: parent, at: CGPoint(x: 5, y: 7))
        let host = try XCTUnwrap(placeholder?.host)
        XCTAssertTrue(host.layer.superlayer === parent)
        XCTAssertEqual(host.layer.frame, CGRect(x: 5, y: 7, width: 60, height: 40))
        weak var released = placeholder
        placeholder?.fadeOut()
        placeholder = nil
        XCTAssertNotNil(released)
        XCTAssertEqual(host.value(of: "leaving"), .bool(true))
        XCTAssertTrue(host.layer.superlayer === parent)
        let deadline = Date().addingTimeInterval(2)
        while host.layer.superlayer != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertNil(host.layer.superlayer)
        XCTAssertNil(released)
    }

    func testPlacingAgainMovesTheSameLayerInsteadOfAddingOne() throws {
        let first = SimpleLayer(), second = SimpleLayer()
        let placeholder = StickerSilhouetteShimmer()
        let size = CGSize(width: 24, height: 18)
        placeholder.update(foregroundColor: .black, shimmeringColor: .white, data: nil, size: size, imageSize: size)
        let layer = try XCTUnwrap(placeholder.host?.layer)
        for origin in [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)] {
            placeholder.place(in: first, at: origin)
            XCTAssertEqual(first.sublayers?.count, 1)
            XCTAssertTrue(layer.superlayer === first)
            XCTAssertEqual(layer.frame, CGRect(origin: origin, size: size))
        }
        placeholder.place(in: second, at: .zero)
        XCTAssertTrue(layer.superlayer === second)
        XCTAssertTrue(first.sublayers?.isEmpty ?? true)
        placeholder.remove()
        XCTAssertNil(layer.superlayer)
    }

    func testSilhouetteShimmerPublishesItsSizeAndBothAlphas() throws {
        let shimmer = StickerSilhouetteShimmer()
        let size = CGSize(width: 40, height: 20)
        shimmer.update(foregroundColor: PlatformColor(rgb: 0x748391, alpha: 0.2), shimmeringColor: PlatformColor(rgb: 0x748391, alpha: 0.35), data: nil, size: size, imageSize: size, blankCornerRadius: 6)
        let state = try XCTUnwrap(shimmer.host).value(of: "silhouette")
        XCTAssertEqual(field(state, "width")?.asDouble, 40)
        XCTAssertEqual(field(state, "height")?.asDouble, 20)
        XCTAssertEqual(field(state, "foreground")?.text, "#748391FF")
        XCTAssertEqual(try XCTUnwrap(field(state, "baseAlpha")?.asDouble), 0.2, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(field(state, "shineAlpha")?.asDouble), 0.35, accuracy: 1e-6)
        XCTAssertEqual(field(state, "radius")?.asDouble, 6)
        XCTAssertEqual(field(state, "image")?.text, "")
    }

    func testShimmerLayerNamesANewSilhouetteOnlyWhenTheThumbnailChanges() throws {
        let layer = StickerShimmer()
        let size = CGSize(width: 40, height: 40)
        let thumbnail = Data([0, 128, 203, 40, 128, 203, 40, 168, 203, 0, 168])
        layer.update(backgroundColor: .white, data: thumbnail, size: size, imageSize: size)
        let first = field(try XCTUnwrap(layer.host).value(of: "shimmer"), "silhouette")?.text
        layer.update(backgroundColor: .white, data: thumbnail, size: size, imageSize: size, cornerRadius: 10)
        XCTAssertEqual(field(layer.host?.value(of: "shimmer"), "silhouette")?.text, first)
        XCTAssertEqual(field(layer.host?.value(of: "shimmer"), "radius")?.asDouble, 10)
        layer.update(backgroundColor: .white, data: Data([1, 2, 3]), size: size, imageSize: size)
        XCTAssertNotEqual(field(layer.host?.value(of: "shimmer"), "silhouette")?.text, first)
        XCTAssertEqual(field(layer.host?.value(of: "shimmer"), "background")?.text, "#FFFFFFFF")
    }
}
