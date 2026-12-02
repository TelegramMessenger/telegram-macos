#if LOOM_BENCH
import Cocoa
import FoundationUtils
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public final class ChatListSearchBench {
    public let controller: ViewController
    private let arguments: SearchControllerArguments
    private let results: ChatListSearchLoomResults?
    private let size: CGSize

    public init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, size: CGSize) {
        self.size = size
        self.arguments = SearchControllerArguments(
            context: context, target: .common(.root), removeRecentPeerId: { _ in }, clearRecent: {},
            openTopPeer: { _ in }, setPeerAsTag: { _ in }, openStory: { _ in },
            openStorySearch: { _ in }, toggleMessageSourceValue: { _ in }, removeAd: { _, _ in },
            approveGlobalSearch: { _, _ in }
        )
        let controller = ViewController(frame: NSRect(origin: .zero, size: size))
        self.controller = controller
        controller.bar = .init(height: 0)
        let results = ChatListSearchLoomResults(context: context, environment: environment)
        self.results = results
        results.mount(in: controller.view, arguments: self.arguments)
        results.onStage = true
    }

    public var settled: Bool { results?.menuView?.hasPendingUpdate != true }

    public func teardownCheck() -> () -> Bool {
        { [weak controller, weak results, weak view = results?.menuView, weak runtime = results?.menuView?.runtime] in
            controller == nil && results == nil && view == nil && runtime == nil
        }
    }

    public func lifecycleChecks(peer: Peer) -> [String] {
        guard let results, let view = results.menuView, let window = view.window else { return ["search window missing"] }
        var failures: [String] = []
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { failures.append(message) }
        }
        func display(_ entries: [ChatListSearchEntry]) {
            let rows = ChatListSearchLoomResults.prepare(entries, context: arguments.context, target: arguments.target)
            results.apply(rows, location: nil, scrollToTop: false, keepSelection: false)
            view.updateNow()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        func display(_ entry: ChatListSearchEntry) { display([entry]) }
        func currentToken() -> Int? {
            guard case let .record(record)? = view.runtime.value(of: "results")?.asList?.first else { return nil }
            return record["token"]?.asInt
        }
        func approval(_ price: Int64) -> ChatListSearchEntry {
            .emptyList(listType: .globalPosts, postState: TelegramGlobalPostSearchState(totalFreeSearches: 3, remainingFreeSearches: 0,
                                                                                      price: StarsAmount(value: price, nanos: 0), unlockTimestamp: nil),
                       isPremium: true, query: "fixture")
        }
        display(approval(10))
        guard let first = currentToken() else { return ["approval token missing"] }
        let samePrice = results.activation("empty.globalPosts", token: first)
        check(samePrice(), "visible approval was rejected")
        display(approval(12))
        check(!samePrice(), "replacement price retained old approval")
        results.invalidate()
        display(approval(10))
        check(!samePrice(), "scope round trip accepted stale approval")

        let enginePeer = EnginePeer(peer)
        func ad(_ id: UInt8) -> ChatListSearchEntry {
            let sponsor = AdPeer(opaqueId: Data([id]), peer: enginePeer, subscribers: nil, sponsorInfo: nil, additionalInfo: nil)
            return .globalPeer(FoundPeer(peer: enginePeer, subscribers: nil), .none, 0, sponsor)
        }
        var impressions: [Data] = []
        results.onAdImpression = { impressions.append($0) }
        results.onStage = false
        display(ad(1))
        check(impressions.isEmpty, "parked tab marked an impression")
        results.onStage = true
        display(ad(1))
        check(impressions == [Data([1])], "committed visible ad was not marked once")
        guard let firstAd = currentToken() else { return failures + ["ad token missing"] }
        let menu = results.activation(ChatListSearchLoomResults.key(.globalPeerId(peer.id)), token: firstAd)
        window.orderOut(nil)
        display(ad(2))
        check(impressions == [Data([1])], "hidden window marked an impression")
        check(!menu(), "old menu accepted a replacement ad in a hidden window")
        window.orderFrontRegardless()
        display(ad(2))
        check(impressions == [Data([1]), Data([2])], "reattached visible ad was not marked once")
        display(ad(2))
        check(impressions.count == 2, "identical placement marked twice")
        display((0..<40).map { .separator(text: "Section \($0)", index: $0, state: .none) } + [ad(3)])
        check(impressions.count == 2, "offscreen ad marked an impression")
        if let scroll = view.firstScroll() {
            view.scroll(scroll, by: scroll.contentSize.height)
            view.updateNow()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        check(impressions == [Data([1]), Data([2]), Data([3])], "scrolled ad was not marked once when visible")

        let keyboardPeers = ChatListLoomBench.sampleUsers(3)
        let keyboardEntries = keyboardPeers.enumerated().map { index, peer -> ChatListSearchEntry in
            .localPeer(RenderedPeer(peer: peer), index, nil, .none, true, true, nil)
        }
        display(keyboardEntries)
        let keys = keyboardEntries.map { ChatListSearchLoomResults.key($0.stableId) }
        results.clearHighlight()
        results.select(keys[0])
        results.moveHighlight(1)
        check(results.keyboardSelection()?.key == keys[1], "Down did not skip the selected row")
        results.moveHighlight(-1)
        check(results.keyboardSelection()?.key == keys[1], "Up did not stop at the previous selectable row")
        results.select(keys[2])
        check(results.keyboardSelection(direction: 1, wraps: true)?.key == keys[0], "Option-Down did not wrap")
        check(results.keyboardSelection(direction: 1, wraps: false) == nil, "Control-Tab wrapped at the end")
        results.clearSelection()
        check(results.keyboardSelection(direction: -1, wraps: false)?.key == keys[2], "Control-Shift-Tab did not start at the last row")
        let token = currentToken()
        let moved = keyboardPeers.reversed().enumerated().map { index, peer in
            ChatListSearchEntry.localPeer(RenderedPeer(peer: peer), index, nil, .none, true, true, nil)
        }
        display(moved)
        check(token.flatMap { results.current(keys[0], token: $0) } != nil, "moving an unchanged peer replaced its activation token")
        return failures
    }

    public func update(_ peers: [Peer], messages: [Message], query: String) {
        var entries: [ChatListSearchEntry] = [.separator(text: "Chats and Contacts", index: 0, state: .none)]
        entries += peers.enumerated().map { index, peer in
            .localPeer(RenderedPeer(peer: peer), index + 1, nil, index % 3 == 0 ? .unmuted(2) : .none, true, true, nil)
        }
        if !messages.isEmpty {
            entries.append(.separator(text: "Messages", index: 20000, state: .none))
            entries += messages.enumerated().map { index, message in
                .message(message, query, nil, nil, index + 20001)
            }
        }
        let arguments = self.arguments
        let size = self.size
        if let results {
            let prepared = Atomic<[ChatListSearchLoomResults.Row]>(value: [])
            let done = DispatchSemaphore(value: 0)
            prepareQueue.async {
                _ = prepared.swap(ChatListSearchLoomResults.prepare(entries, context: arguments.context, target: arguments.target))
                done.signal()
            }
            done.wait()
            results.apply(prepared.with { $0 }, location: nil, scrollToTop: false, keepSelection: false)
        }
        controller.readyOnce()
    }
}
#endif
