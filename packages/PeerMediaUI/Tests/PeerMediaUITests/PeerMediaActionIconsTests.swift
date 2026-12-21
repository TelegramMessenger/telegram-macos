import AppKit
import XCTest
@testable import PeerMediaUI

final class PeerMediaActionIconsTests: XCTestCase {
    private func makeImage() -> CGImage {
        let ctx = CGContext(
            data: nil,
            width: 2,
            height: 2,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    private func makeProfile(
        background: NSColor = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1),
        accent: NSColor = NSColor(srgbRed: 0.2, green: 0.56, blue: 0.92, alpha: 1),
        grayText: NSColor = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.55, alpha: 1)
    ) -> PeerMediaProfileColors {
        let image = makeImage()
        return PeerMediaProfileColors(
            backgroundColor: background,
            textColor: .white,
            accentColor: accent,
            borderColor: .gray,
            grayForeground: .darkGray,
            grayTextColor: grayText,
            selectedImage: image,
            unselectedImage: image
        )
    }

    func testProfileColorFactsEncodeSRGBHexForSkinIconTinting() {
        let profile = makeProfile(
            background: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1),
            accent: NSColor(srgbRed: 0.2, green: 0.5647059, blue: 0.9254902, alpha: 1),
            grayText: NSColor(srgbRed: 0.5568627, green: 0.5568627, blue: 0.5764706, alpha: 1)
        )
        XCTAssertEqual(PeerMediaProfileColors.hex(profile.backgroundColor), "#000000ff")
        XCTAssertEqual(PeerMediaProfileColors.hex(profile.accentColor), "#3390ecff")
        XCTAssertEqual(profile.grayTextHex, "#8e8e93ff")
    }

    func testProfileColorFactsDistinguishDayAndNightPalettes() {
        let day = makeProfile(
            background: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            accent: NSColor(srgbRed: 0, green: 0.4784314, blue: 1, alpha: 1),
            grayText: NSColor(srgbRed: 0.427451, green: 0.427451, blue: 0.4470588, alpha: 1)
        )
        let night = makeProfile(
            background: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1),
            accent: NSColor(srgbRed: 0.0392157, green: 0.5176471, blue: 1, alpha: 1),
            grayText: NSColor(srgbRed: 0.5960784, green: 0.5960784, blue: 0.6156863, alpha: 1)
        )
        XCTAssertNotEqual(PeerMediaProfileColors.hex(day.backgroundColor), PeerMediaProfileColors.hex(night.backgroundColor))
        XCTAssertNotEqual(PeerMediaProfileColors.hex(day.accentColor), PeerMediaProfileColors.hex(night.accentColor))
        XCTAssertNotEqual(day.grayTextHex, night.grayTextHex)
    }
}
