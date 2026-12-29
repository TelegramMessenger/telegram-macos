import XCTest
import Cocoa
import SwiftSignalKit
import TelegramCore
import LoomAppKit; import FoundationUtils; import Colors
import TelegramTheme
@testable import StoriesUI
@testable import StoryContent

final class StorySharingTests: XCTestCase {
    private let ownerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))

    override func setUp() {
        super.setUp()
        StoriesTestTheme.installWithApplication()
        NSApp.setActivationPolicy(.accessory)
    }

    private final class DeferredStory: StoryLayoutView {
        let loaded = ValuePromise<Bool>(false, ignoreRepeated: true)

        override var getReady: Signal<Bool, NoError> {
            return loaded.get() |> filter { $0 } |> take(1)
        }
    }

    func testSkippingAnUnreadyStoryKeepsOnlyTheLastDisplayedMediaUntilItsReplacementIsReady() {
        let size = NSMakeSize(600, 700)
        let viewer = StoryListView(size: size)
        let host = NSView(frame: size.bounds)
        let controls = NSView(frame: host.bounds)
        host.addSubview(controls)
        let first = DeferredStory(frame: host.bounds)
        host.addSubview(first.surface)
        first.loaded.set(true)
        viewer.revealWhenReady(first, replacing: nil)
        var visible = first
        for _ in 0 ..< 80 {
            let skipped = DeferredStory(frame: host.bounds)
            host.addSubview(skipped.surface)
            viewer.revealWhenReady(skipped, replacing: visible)
            XCTAssertTrue(visible.surface.superview === host)
            let next = DeferredStory(frame: host.bounds)
            host.addSubview(next.surface)
            viewer.revealWhenReady(next, replacing: skipped)
            XCTAssertNil(skipped.surface.superview)
            skipped.loaded.set(true)
            XCTAssertTrue(visible.surface.superview === host)
            XCTAssertTrue(next.surface.superview === host)
            next.loaded.set(true)
            XCTAssertNil(visible.surface.superview)
            XCTAssertTrue(next.surface.superview === host)
            XCTAssertTrue(controls.superview === host)
            XCTAssertEqual(host.subviews.count, 2)
            visible = next
        }
    }

    func testListTransitionUsesTheFocusedAuthorsTileOnOpenAndClose() {
        let group = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101))
        let message = EngineMessage.Id(peerId: group, namespace: 0, id: 33)
        let groupTile = NSView(frame: NSRect(x: 12, y: 20, width: 90, height: 120))
        let authorTile = NSView(frame: NSRect(x: 104, y: 20, width: 90, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 180), styleMask: .borderless, backing: .buffered, defer: false)
        guard let host = window.contentView else { return XCTFail() }
        host.addSubview(groupTile)
        host.addSubview(authorTile)
        let source = testStory(id: 7, owner: ownerId)
        var focused: StoryContentItem? = StoryContentItem(position: 1, dayCounters: nil, peer: source.peer, storyItem: source.storyItem, itemPeer: source.peer)
        let transition = StoryViewerLoomLibrary.listTransition(.init(peerId: ownerId, id: 7, messageId: message, transitionSlot: { [ownerId] peerId, messageId, id in
            XCTAssertEqual(messageId, message)
            guard id == 7 else { return nil }
            return ObjectIdentifier(peerId == ownerId ? authorTile : groupTile)
        }), groupId: group, focused: { focused })

        func endpoint() -> NSRect? {
            guard let slot = transition?.transitionSlot?(group, message, 7), let tile = host.subviews.first(where: { ObjectIdentifier($0) == slot }) else { return nil }
            return StoryMorphEndpoint.resolve(tile, in: host)?.shape.rect
        }
        defer { window.orderOut(nil) }
        XCTAssertEqual(endpoint(), authorTile.frame)
        focused = testStory(id: 7, owner: ownerId)
        XCTAssertEqual(endpoint(), groupTile.frame)
        focused = nil
        XCTAssertNil(transition?.transitionSlot?(group, message, 8))
    }
}
