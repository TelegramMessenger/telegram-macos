@testable import AppWiring
import InputDataUI
import LoomCore
@testable import PeerMediaUI
import FeatureNavigation
import TelegramUtils
import AppAnalytics
import ChatCore
import Postbox
import TelegramCore
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import PeerInfoUI

final class PeerInfoWiringTests: WiringTestCase {
    func testMediaTabsOfAProfileTakeTheColorsOfItsCard() throws {
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255]))
        let color = { (value: CGFloat) in PlatformColor(red: value, green: 0.5, blue: 0.25, alpha: 1) }
        let card = PeerInfoRowTheme(backgroundColor: color(0.1), grayForeground: color(0.2), borderColor: color(0.4), accentColor: color(0.5), textColor: color(0.7), grayTextColor: color(0.8),
                                    unselectedImage: image, selectedImage: image)
        var seen: ProfileColors??
        _ = PeerMediaTab.profileColors(LoomScreenArguments(native: ["colors": Signal<ProfileColors?, NoError>.single(card.colors)])).start(next: { seen = $0 })
        XCTAssertEqual(try XCTUnwrap(try XCTUnwrap(seen)), ProfileColors(backgroundColor: color(0.1), textColor: color(0.7), accentColor: color(0.5), borderColor: color(0.4), grayForeground: color(0.2), grayTextColor: color(0.8), selectedImage: image, unselectedImage: image))
        _ = PeerMediaTab.profileColors(LoomScreenArguments()).start(next: { seen = $0 })
        XCTAssertNil(try XCTUnwrap(seen))
    }

    func testThePhotosPageProvidesItsOwnSearch() throws {
        let context = try account()
        AppHooks.install { nil }
        let chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        let page = try XCTUnwrap(LoomScreens.controller("peermedia.photos", context: context, native: ["peerId": context.peerId, "tags": MessageTags.photoOrVideo, "interaction": chat, "analytics": Analytics.shared.unresolvedContext()]) as? LoomScreenController)
        let search: AnyObject? = page.hostObject("peermedia.search")
        XCTAssertTrue(search is any PeerMediaSearchable)
    }
}
