import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import ChatListUI

final class ChatListPluginBadgesTests: ChatListTestCase {
    func testBadgesMountAtDrawnRowFramesAndRecycleOnScroll() throws {
        let list = try KeyboardList(selected: 1, height: 280)
        let view = list.view

        let badgeDocument = try LoomCompiler.compile(#"Text("Tag")"#)
        let targets: Set<String> = ["chat-2", "chat-3", "chat-10"]
        var created: [String: any LoomPageView] = [:]
        var factoryCalls: [String] = []
        func makeBadge(for key: String) -> (any LoomPageView)? {
            guard targets.contains(key) else { return nil }
            factoryCalls.append(key)
            let badge = LoomPlatformView.openPage(document: badgeDocument, frame: CGRect(x: 0, y: 0, width: 70, height: 16))
            created[key] = badge
            return badge
        }

        var badges: ChatListPluginBadges? = ChatListPluginBadges()
        badges?.update(in: view, badge: makeBadge)

        XCTAssertEqual(Set(created.keys), ["chat-2", "chat-3"])
        XCTAssertEqual(factoryCalls.count, 2)
        for key in ["chat-2", "chat-3"] {
            let badge = try XCTUnwrap(created[key])
            XCTAssertEqual(badge.allowsHitTest?(CGPoint(x: 5, y: 5)), false)
            try expectBadge(badge, on: key, in: view)
        }

        badges?.update(in: view, badge: makeBadge)
        XCTAssertEqual(factoryCalls.count, 2)

        list.scrollTo(560)
        badges?.update(in: view, badge: makeBadge)

        XCTAssertNil(created["chat-2"]?.superview)
        XCTAssertNil(created["chat-3"]?.superview)
        let badge10 = try XCTUnwrap(created["chat-10"])
        try expectBadge(badge10, on: "chat-10", in: view)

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
        let view = LoomPlatformView.openPage(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 300, height: 120))
        view.updateNow()

        let badgeDocument = try LoomCompiler.compile(#"Text("Tag")"#)
        var mounted: (any LoomPageView)?
        let badges = ChatListPluginBadges()
        badges.update(in: view) { key in
            guard key == "row-2" else { return nil }
            let badge = LoomPlatformView.openPage(document: badgeDocument, frame: CGRect(x: 0, y: 0, width: 60, height: 16))
            mounted = badge
            return badge
        }

        let badge = try XCTUnwrap(mounted)
        try expectBadge(badge, on: "row-2", in: view)
    }

    private func expectBadge(_ badge: any LoomPageView, on key: String, in view: any LoomPageView, file: StaticString = #filePath, line: UInt = #line) throws {
        let rect = view.renderedFrame(try XCTUnwrap(view.element(withId: key), file: file, line: line))
        XCTAssertTrue(badge.superview === view, file: file, line: line)
        XCTAssertEqual(badge.frame.origin.x, rect.maxX - badge.frame.width - 12, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(badge.frame.origin.y, rect.minY + 5, accuracy: 0.5, file: file, line: line)
    }
}
