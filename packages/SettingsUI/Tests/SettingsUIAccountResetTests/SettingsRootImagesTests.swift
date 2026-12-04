import XCTest
import AppKit
import TelegramTheme
import TGUIKit
import LoomCore
@testable import SettingsUI

final class SettingsRootImagesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func served(_ key: String) throws -> CGImage {
        var result: CGImage?
        _ = SettingsRootImages(fallback: nil).loadImage("settingsRoot:0:\(key)", size: CGSize(width: 24, height: 24), scale: 2, update: { image, _ in result = image })
        return try XCTUnwrap(result, key)
    }

    private func pixels(_ image: CGImage, flip: Bool = false) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if flip {
            ctx.translateBy(x: 0, y: CGFloat(image.height))
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    private func assertServedAsIs(_ key: String, _ source: CGImage, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertNotEqual(pixels(source), pixels(source, flip: true), "\(key) is symmetric, the check proves nothing", file: file, line: line)
        XCTAssertEqual(pixels(try served(key)), pixels(source), "\(key) is drawn upright by its generator and must not be flipped again", file: file, line: line)
    }

    func testGeneratedTrailingIconsKeepTheirOrientation() throws {
        try assertServedAsIs("notificationsDenied", TelegramThemeHooks.shared.image(.iconMessageSentFailed).precomposed())
        if let shield = lockdownShieldImage() {
            try assertServedAsIs("lockdown", shield)
        }
    }

    func testTheNewBadgeIsDrawnByTheDocumentNotServedAsAnImage() {
        let images = SettingsRootImages(fallback: nil)
        for key in ["newBadge", "newBadgeAccent"] {
            var result: CGImage?
            _ = images.loadImage("settingsRoot:0:\(key)", size: CGSize(width: 24, height: 24), scale: 2, update: { image, _ in result = image })
            XCTAssertNil(result, key)
        }
    }

    func testThemeIconsDrawnForFlippedLegacyRowsAreTurnedUpright() throws {
        let icon = theme.icons.settingsGeneral
        XCTAssertEqual(pixels(try served("settingsGeneral")), pixels(icon, flip: true))
    }
}
