import Foundation
import XCTest
@testable import AssistantStudio

final class StudioStageLayoutTests: XCTestCase {
    func testEverySurfaceKeepsItsSizeAndOpeningRule() {
        let expected: [StudioStageSurface: (CGFloat, CGFloat, Bool)] = [
            .floatingPanel: (360, 480, true), .sidePanel: (320, 560, true), .settings: (420, 480, true), .tab: (380, 620, true),
            .widget: (290, 320, true), .chatInputAccessory: (420, 44, true), .page: (640, 560, true), .modal: (440, 520, true),
            .chatListMenu: (640, 560, false), .emptyChat: (640, 560, false), .command: (360, 480, false), .link: (360, 480, false),
        ]
        for surface in StudioStageSurface.allCases {
            let size = surface.size(compact: false)
            XCTAssertEqual(size.width, expected[surface]?.0, surface.rawValue)
            XCTAssertEqual(size.height, expected[surface]?.1, surface.rawValue)
            XCTAssertEqual(surface.opensImmediately, expected[surface]?.2, surface.rawValue)
        }
        XCTAssertEqual(StudioStageSurface.widget.size(compact: true), CGSize(width: 290, height: 156))
        XCTAssertEqual(StudioStageSurface.modal.size(compact: true), CGSize(width: 440, height: 520))
    }

    func testCommandsAndLinksShowTheTextThatRunsThem() {
        XCTAssertEqual(StudioStageSurface.command.invocation(plugin: "assistant.unread", trigger: "unread"), "/unread status")
        XCTAssertEqual(StudioStageSurface.command.invocation(plugin: "assistant.unread", trigger: nil), "/ status")
        XCTAssertEqual(StudioStageSurface.link.invocation(plugin: "assistant.unread", trigger: "open"), "tg://plugin?id=assistant.unread&route=open&payload=demo")
        XCTAssertEqual(StudioStageSurface.modal.invocation(plugin: "assistant.unread", trigger: "open"), "")
        XCTAssertEqual(StudioStageSurface.command.payload, "status")
        XCTAssertEqual(StudioStageSurface.link.payload, "demo")
        XCTAssertEqual(StudioStageSurface.page.payload, "")
    }

    func testTheWindowGrowsWithThePluginAndKeepsRoomForTheChrome() {
        let narrow = CGSize(width: 290, height: 156), wide = CGSize(width: 640, height: 560)
        XCTAssertEqual(StudioStageSurface.contentSize(surface: narrow, chromeHeight: 120, showsPlugin: false), CGSize(width: 420, height: 120))
        XCTAssertEqual(StudioStageSurface.contentSize(surface: narrow, chromeHeight: 120, showsPlugin: true), CGSize(width: 420, height: 290))
        XCTAssertEqual(StudioStageSurface.contentSize(surface: wide, chromeHeight: 120, showsPlugin: true), CGSize(width: 668, height: 694))
    }

    func testTheLogKeepsFortyLinesAndShowsTheLastEight() {
        var log = StudioStageLog()
        XCTAssertTrue(log.visible.isEmpty)
        (0..<3).forEach { log.append("line \($0)") }
        XCTAssertEqual(log.visible.map(\.key), ["0", "1", "2"])
        (3..<45).forEach { log.append("line \($0)") }
        XCTAssertEqual(log.lines.count, 40)
        XCTAssertEqual(log.lines.first, "line 5")
        XCTAssertEqual(log.visible.map(\.key), (32..<40).map(String.init))
        XCTAssertEqual(log.visible.map(\.text), (37..<45).map { "line \($0)" })
    }

    func testTheBubbleStaysInTheCornerAndShrinksInAShortHost() {
        let large = StudioBubbleLayout.frame(in: CGSize(width: 1380, height: 840))
        XCTAssertEqual(large, CGRect(x: 956, y: 10, width: 440, height: 552))
        let short = StudioBubbleLayout.frame(in: CGSize(width: 900, height: 500))
        XCTAssertEqual(short, CGRect(x: 476, y: 10, width: 440, height: 454))
        XCTAssertEqual(StudioBubbleLayout.frame(in: CGSize(width: 900, height: 20)).height, 0)
    }
}
