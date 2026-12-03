import XCTest
import LoomCore
import TGUIKit
@testable import ChatUI

final class ChatHeaderStackRecordTests: XCTestCase {
    private let legacy = [
        "GlassContainerView add order: rightGhost, centerGhost, backGhost, then ChatHeaderController's panel glass and the inline pinned glass",
        "ChatHeaderController.glassTargetFrame insets the panel glass by 1 pt on each side",
        "On removal the panel and inline pinned glass leave with a 0.2 s fade; the bubble ghosts hide at once",
        "setGhostFrame follows the layout transition; .spring uses the bezier (0.5, 1 + 0.4 / 3, 1, 1)",
    ]

    private func regions(_ value: Value) -> [LoomRecord] {
        guard case let .record(fields) = value, case let .list(items)? = fields["regions"] else { return [] }
        return items.compactMap { item in
            if case let .record(region) = item { return region }
            return nil
        }
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(fields) = value else { return nil }
        return fields[key]
    }

    func testRegionsAreOrderedLikeTheLegacyGhosts() {
        let input = [
            ChatHeaderStackRegion(id: "pinned", frame: NSMakeRect(300, 12, 158, 40), fadesOut: true),
            ChatHeaderStackRegion(id: "back", frame: NSMakeRect(12, 12, 40, 40)),
            ChatHeaderStackRegion(id: "panels", frame: NSMakeRect(12, 62, 576, 36), glassInset: ChatHeaderStackLoom.panelsGlassInset, fadesOut: true),
            ChatHeaderStackRegion(id: "pill", frame: NSMakeRect(62, 12, 396, 40)),
            ChatHeaderStackRegion(id: "cluster", frame: NSMakeRect(468, 12, 120, 40)),
        ]
        let record = ChatHeaderStackLoom.record(input, height: 98, glass: true, tint: .list([]), appearance: "", motion: .none)
        XCTAssertEqual(regions(record).compactMap { $0["id"]?.text }, ["cluster", "pill", "back", "panels", "pinned"], legacy[0])
    }

    func testPanelGlassIsInsetByOnePoint() {
        let region = ChatHeaderStackRegion(id: "panels", frame: NSMakeRect(12, 62, 576, 36), glassInset: ChatHeaderStackLoom.panelsGlassInset)
        XCTAssertEqual(region.glassFrame, NSMakeRect(13, 62, 574, 36), legacy[1])
        let record = ChatHeaderStackLoom.record([region], height: 98, glass: true, tint: .list([]), appearance: "", motion: .none)
        let item = regions(record)[0]
        XCTAssertEqual(item["gx"]?.asDouble, 13, legacy[1])
        XCTAssertEqual(item["gw"]?.asDouble, 574, legacy[1])
    }

    func testOnlyFadingRegionsCarryAnExit() {
        let record = ChatHeaderStackLoom.record([
            ChatHeaderStackRegion(id: "back", frame: NSMakeRect(12, 12, 40, 40)),
            ChatHeaderStackRegion(id: "panels", frame: NSMakeRect(12, 62, 576, 36), fadesOut: true),
        ], height: 98, glass: true, tint: .list([]), appearance: "", motion: .none)
        let items = regions(record)
        XCTAssertEqual(items[0]["exit"], .string(""), legacy[2])
        XCTAssertEqual(items[1]["exit"], .string("|fade/0.2"), legacy[2])
    }

    func testMotionFollowsTheLayoutTransition() {
        XCTAssertEqual(ChatHeaderStackLoom.motion(.immediate), .none, legacy[3])
        XCTAssertEqual(ChatHeaderStackLoom.motion(.animated(duration: 0.2, curve: .easeOut)), ChatHeaderLoomMotion(duration: 0.2, curve: "easeOut"), legacy[3])
        XCTAssertEqual(ChatHeaderStackLoom.motion(.animated(duration: 0.3, curve: .spring)), ChatHeaderLoomMotion(duration: 0.3, curve: ChatHeaderStackLoom.springCurve), legacy[3])
        let record = ChatHeaderStackLoom.record([], height: 62, glass: true, tint: .list([]), appearance: "dark", motion: ChatHeaderStackLoom.motion(.animated(duration: 0.3, curve: .spring)))
        XCTAssertEqual(field(record, "duration")?.asDouble, 0.3, legacy[3])
        XCTAssertEqual(field(record, "curve"), .string("cubic-bezier(0.5, 1.1333333, 1, 1)"), legacy[3])
        XCTAssertEqual(field(record, "appearance"), .string("dark"), legacy[3])
    }
}
