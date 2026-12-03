import XCTest
import SwiftSignalKit
import TGUIKit
import AvatarUI
import TelegramTheme
@testable import PeerInfoUI
import LoomCore

final class PeerInfoHeadRingLoomTests: XCTestCase {
    private func input(story: PeerInfoHeadRingStory?) -> PeerInfoHeadRingInput {
        PeerInfoHeadRingInput(ring: 120, story: story, ringVisible: true, loading: true, animated: true)
    }

    func testColours() {
        let main = NSColor(rgb: 0x336699)
        let accent = NSColor(rgb: 0x0000ff), muted = NSColor(rgb: 0x777777)
        let profile = PeerInfoHeadRingLoomLibrary.colors(profile: (main, nil), monochrome: false, accent: accent, muted: muted)
        XCTAssertEqual(profile.basic, [main.lighter(), main.lighter().withAlphaComponent(0.8)])
        XCTAssertEqual(profile.close, profile.basic)
        XCTAssertEqual(profile.stream, PeerInfoHeadRingColors.default.stream)
        let secondary = NSColor(rgb: 0x993366)
        XCTAssertEqual(PeerInfoHeadRingLoomLibrary.colors(profile: (main, secondary), monochrome: false, accent: accent, muted: muted).basic, [main.lighter(), secondary])
        XCTAssertEqual(PeerInfoHeadRingLoomLibrary.colors(profile: nil, monochrome: false, accent: accent, muted: muted), .default)
        let mono = PeerInfoHeadRingLoomLibrary.colors(profile: (main, nil), monochrome: true, accent: accent, muted: muted)
        XCTAssertEqual(mono.basic, [accent, muted])
        XCTAssertEqual(mono.close, [muted, accent])
        XCTAssertEqual(mono.stream, [accent, accent])
    }

    func testStoryFromComponent() {
        let component = AvatarStoryIndicatorComponent(hasUnseen: true, hasUnseenCloseFriendsItems: true, hasLiveItems: false, theme: theme, activeLineWidth: 2, inactiveLineWidth: 1, counters: .init(totalCount: 5, unseenCount: 2), isRoundedRect: true)
        let story = PeerInfoHeadRingLoomLibrary.story(component, colors: .default)
        XCTAssertEqual(story.count, 5)
        XCTAssertEqual(story.unseen, 2)
        XCTAssertTrue(story.active)
        XCTAssertTrue(story.close)
        XCTAssertFalse(story.live)
        XCTAssertTrue(story.rounded)
        XCTAssertEqual(story.lineWidth, 2)
        XCTAssertEqual(story.seenWidth, 1)
        let colors = theme.colors
        let seen = colors.isDark ? colors.grayText.withAlphaComponent(0.5) : NSColor(rgb: 0xD8D8E1)
        XCTAssertEqual(story.seen, [seen, seen])
    }

    func testRecord() {
        let story = PeerInfoHeadRingStory(count: 3, unseen: 1, active: true, close: false, live: true, rounded: false, colors: .default, seen: [NSColor(rgb: 0xD8D8E1), NSColor(rgb: 0xD8D8E1)], lineWidth: 2, seenWidth: 1)
        guard case let .record(record) = PeerInfoHeadRingLoomLibrary.record(input(story: story)) else {
            return XCTFail("Missing ring record")
        }
        XCTAssertEqual(record["ring"], .double(120))
        XCTAssertEqual(record["story"], .bool(true))
        XCTAssertEqual(record["ringVisible"], .bool(true))
        XCTAssertEqual(record["count"], .double(3))
        XCTAssertEqual(record["unseen"], .double(1))
        XCTAssertEqual(record["active"], .bool(true))
        XCTAssertEqual(record["live"], .bool(true))
        XCTAssertEqual(record["loading"], .bool(true))
        XCTAssertEqual(record["animated"], .bool(true))
        XCTAssertEqual(record["colors"], .list([.string("#34c76fff"), .string("#3da1fdff")]))
        XCTAssertEqual(record["closeColors"], .list([.string("#7cd636ff"), .string("#26b470ff")]))
        XCTAssertEqual(record["liveColors"], .list([.string("#ff3777ff"), .string("#ff2d55ff")]))
        XCTAssertEqual(record["seen"], .list([.string("#d8d8e1ff"), .string("#d8d8e1ff")]))
        guard case let .record(empty) = PeerInfoHeadRingLoomLibrary.record(input(story: nil)) else { return XCTFail("Missing ring record") }
        XCTAssertEqual(empty["story"], .bool(false))
        XCTAssertEqual(PeerInfoHeadRingLoomLibrary.hex(NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 0.8)), "#ff0080cc")
    }

    func testHexHelpersMatchAcrossRowsAndHeadRing() {
        let samples: [(NSColor, String)] = [
            (NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 0.8), "#ff0080cc"),
            (NSColor(srgbRed: -0.2, green: 1.5, blue: 0, alpha: 1), "#00ff00ff"),
            (.white, "#ffffffff"),
            (.black, "#000000ff"),
            (.clear, "#00000000"),
        ]
        for (color, expected) in samples {
            XCTAssertEqual(PeerInfoHeadRingLoomLibrary.hex(color), expected)
            XCTAssertEqual(PeerInfoLoomRowsItem.hex(color), expected)
        }
        let pattern = NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))
        XCTAssertEqual(PeerInfoHeadRingLoomLibrary.hex(pattern), "#00000000")
    }

    func testLoadingTracker() {
        let loading = PeerInfoHeadRingLoading()
        var pending: [() -> Void] = []
        loading.scheduleDelayed = { pending.append($0) }
        var changes = 0
        loading.changed = { changes += 1 }
        let firstDisposable = loading.push(.never())
        XCTAssertTrue(loading.isLoading)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(pending.count, 1)
        pending.removeFirst()()
        XCTAssertEqual(changes, 1)
        let second = loading.push(.never())
        XCTAssertTrue(loading.isLoading)
        firstDisposable.dispose()
        XCTAssertTrue(loading.isLoading)
        second.dispose()
        XCTAssertFalse(loading.isLoading)
        let done = loading.push(.complete())
        let drained = expectation(description: "completed")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertFalse(loading.isLoading)
        done.dispose()
    }

    func testFrames() {
        let collapsed = NSMakeSize(120, 120).centered(in: NSRect(x: 0, y: 0, width: 120, height: 120))
        XCTAssertEqual(PeerInfoHeadRingLoomLibrary.photoFrame(legacy: collapsed, inset: 3), NSRect(x: 3, y: 3, width: 114, height: 114))
        let expanded = NSMakeSize(120, 120).centered(in: NSRect(x: 0, y: 0, width: 600, height: 450))
        XCTAssertEqual(PeerInfoHeadRingLoomLibrary.photoFrame(legacy: expanded, inset: 0), expanded)
        XCTAssertEqual(PeerInfoHeadRingLoomLibrary.photoFrame(legacy: expanded, inset: nil), expanded)
    }
}
