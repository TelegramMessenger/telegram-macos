@testable import AppWiring
import InputDataUI
import LoomCore
import PeerMediaUI
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import PeerInfoUI

final class PeerInfoWiringTests: XCTestCase {
    func testMediaTabsOfAProfileTakeTheColorsOfItsCard() throws {
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255]))
        let color = { (value: CGFloat) in PlatformColor(red: value, green: 0.5, blue: 0.25, alpha: 1) }
        let card = PeerInfoRowTheme(backgroundColor: color(0.1), grayForeground: color(0.2), highlightColor: color(0.3), borderColor: color(0.4), accentColor: color(0.5), secondaryColor: color(0.6),
                                    textColor: color(0.7), grayTextColor: color(0.8), redColor: color(0.9), indicatorColor: color(0.95), unselectedImage: image, selectedImage: image)
        connectPeerMedia()
        var seen: PeerMediaProfileColors??
        _ = PeerMediaUIHooks.profileColors(LoomScreenArguments(native: ["colors": Signal<PeerInfoRowTheme?, NoError>.single(card)])).start(next: { seen = $0 })
        XCTAssertEqual(try XCTUnwrap(try XCTUnwrap(seen)), PeerMediaProfileColors(backgroundColor: color(0.1), textColor: color(0.7), accentColor: color(0.5), borderColor: color(0.4), grayForeground: color(0.2), grayTextColor: color(0.8), selectedImage: image, unselectedImage: image))
        _ = PeerMediaUIHooks.profileColors(LoomScreenArguments()).start(next: { seen = $0 })
        XCTAssertNil(try XCTUnwrap(seen))
    }
}
