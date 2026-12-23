import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import ChatListUI

final class ChatListPluginBadgesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testBadgesMountAtDrawnRowFramesAndRecycleOnScroll() throws {
        let keys = (1...30).map { "chat-\($0)" }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "chatlist.list", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let rows: [Value] = keys.enumerated().map { index, key in
            .record([
                "id": .string(key),
                "kind": .string("chat"),
                "title": .string(key),
                "next": .string(index + 1 < keys.count ? keys[index + 1] : ""),
                "swipe": .null,
            ])
        }
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chats.dialogRows") { _, _, update in
            update(.record([
                "head": .list([.record(["id": .string("space"), "kind": .string("space")])]),
                "pinned": .list(Array(rows.prefix(2))),
                "rest": .list(Array(rows.dropFirst(2))),
            ]))
            return {}
        }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(
            document: document,
            context: context,
            initialState: ["selected": .string("chat-1"), "spaceHeight": .double(0)],
            frame: CGRect(x: 0, y: 0, width: 380, height: 280),
            trust: .app
        )
        view.hostedViewsFollowScroll = true
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())

        let badgeDocument = try LoomCompiler.compile(#"Text("Tag")"#)
        let targets: Set<String> = ["chat-2", "chat-3", "chat-10"]
        var created: [String: LoomView] = [:]
        var factoryCalls: [String] = []
        func makeBadge(for key: String) -> LoomView? {
            guard targets.contains(key) else { return nil }
            factoryCalls.append(key)
            let badge = LoomView(document: badgeDocument, frame: CGRect(x: 0, y: 0, width: 70, height: 16))
            created[key] = badge
            return badge
        }

        var badges: ChatListPluginBadges? = ChatListPluginBadges()
        badges?.update(in: view, badge: makeBadge)

        XCTAssertEqual(Set(created.keys), ["chat-2", "chat-3"])
        XCTAssertEqual(factoryCalls.count, 2)
        for key in ["chat-2", "chat-3"] {
            let badge = try XCTUnwrap(created[key])
            let row = try XCTUnwrap(view.element(id: key))
            let rect = view.renderedFrame(row)
            XCTAssertTrue(badge.superview === view)
            XCTAssertEqual(badge.allowsHitTest?(CGPoint(x: 5, y: 5)), false)
            XCTAssertEqual(badge.frame.origin.x, rect.maxX - badge.frame.width - 12, accuracy: 0.5)
            XCTAssertEqual(badge.frame.origin.y, rect.minY + 5, accuracy: 0.5)
        }

        badges?.update(in: view, badge: makeBadge)
        XCTAssertEqual(factoryCalls.count, 2)

        view.scroll(scroll, toOffset: 560, animated: false)
        view.updateNow()
        badges?.update(in: view, badge: makeBadge)

        XCTAssertNil(created["chat-2"]?.superview)
        XCTAssertNil(created["chat-3"]?.superview)
        let badge10 = try XCTUnwrap(created["chat-10"])
        let row10 = try XCTUnwrap(view.element(id: "chat-10"))
        let rect10 = view.renderedFrame(row10)
        XCTAssertTrue(badge10.superview === view)
        XCTAssertEqual(badge10.frame.origin.x, rect10.maxX - badge10.frame.width - 12, accuracy: 0.5)
        XCTAssertEqual(badge10.frame.origin.y, rect10.minY + 5, accuracy: 0.5)

        badges = nil
        XCTAssertNil(badge10.superview)
    }

    func testBadgesSkipLeadingEmptyTransparentChildInLazyRow() throws {
        let source = """
        state showPrefix = false
        state items = ["row-1", "row-2"]
        ScrollView {
            List(spacing: 0) {
                for item in items key item {
                    if showPrefix { Rect().frame(height: 10).fillWidth() }
                    HStack { Text(item) }.frame(height: 50).fillWidth().id(item)
                }
            }
        }.fillWidth().fillHeight()
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 300, height: 120))
        view.updateNow()

        let badgeDocument = try LoomCompiler.compile(#"Text("Tag")"#)
        var mounted: LoomView?
        let badges = ChatListPluginBadges()
        badges.update(in: view) { key in
            guard key == "row-2" else { return nil }
            let badge = LoomView(document: badgeDocument, frame: CGRect(x: 0, y: 0, width: 60, height: 16))
            mounted = badge
            return badge
        }

        let badge = try XCTUnwrap(mounted)
        let row = try XCTUnwrap(view.element(id: "row-2"))
        let rect = view.renderedFrame(row)
        XCTAssertTrue(badge.superview === view)
        XCTAssertEqual(badge.frame.origin.x, rect.maxX - badge.frame.width - 12, accuracy: 0.5)
        XCTAssertEqual(badge.frame.origin.y, rect.minY + 5, accuracy: 0.5)
    }
}
