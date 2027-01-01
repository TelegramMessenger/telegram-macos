@testable import AppWiring
import InputDataUI
import LoomApp
@testable import PeerMediaUI
import FeatureNavigation
import TelegramUtils
import AppAnalytics
import ChatCore
import ChatUI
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
        let page = try XCTUnwrap(LoomScreens.controller("peermedia.photos", context: context, native: ["peerId": context.peerId, "tags": EngineMessage.Tags.photoOrVideo, "interaction": chat, "analytics": Analytics.shared.unresolvedContext()]) as? LoomScreenController)
        let search: AnyObject? = page.hostObject("peermedia.search")
        XCTAssertTrue(search is any PeerMediaSearchable)
    }

    func testEmbeddedTabsOfferOnlyWhatWorksThere() throws {
        let context = try account(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context), me = wiringUser(context.peerId, "Me")
        AppHooks.install { nil }
        _ = context.account.postbox.transaction { $0.updatePeersInternal([me]) { $1 } }.start()
        for mode in ["polls", "saved"] {
            var handled: [EngineMessage.Id] = [], offered: [String]?
            chat.deleteMessages = { ids, _ in handled += ids }
            chat.forwardMessages = { handled += $0.map(\.id) }
            let page = LoomScreens.controller("chat.screen", context: context, state: ["profileTab": .string(mode)], native: ["peerId": context.peerId, "interaction": chat, "analytics": Analytics.shared.unresolvedContext(), "embedded": true]) as? LoomScreenController
            let tab = try XCTUnwrap((page?.pageSession as? ChatInterfaceController)?.chatInteraction)
            let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: me.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: me, text: "Poll", attributes: [], media: [], peers: EngineSimpleDictionary([me.id: me]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            _ = chatMenuItems(for: message, entry: nil, textLayout: nil, chatInteraction: tab).start(next: { menu in
                offered = menu.map(\.title)
                menu.filter { ["Forward", "Delete"].contains($0.title) }.forEach { $0.handler?() }
            })
            waitUntil("the menu") { offered != nil }
            let titles = try XCTUnwrap(offered)
            XCTAssertEqual(Set(titles).intersection(["Reply", "Select", "Forward", "Delete"]), mode == "saved" ? [] : ["Forward", "Delete"])
            XCTAssertEqual(handled, mode == "saved" ? [] : [message.id, message.id])
            if mode == "saved" {
                let page = try XCTUnwrap(page)
                page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 520, height: 640))
                let search = PeerMediaSavedSearch()
                search.attach(page)
                let limit = String(repeating: "é", count: 2_048)
                for query in [limit, limit + "a"] {
                    search.setSearchValue(.single(SearchState(state: .Focus, request: query)))
                    guard case let .record(searchState)? = page.application?.value(of: "search") else { return XCTFail("Missing Saved search state") }
                    XCTAssertEqual(searchState["query"]?.asString, limit)
                }
            }
        }
    }
}
