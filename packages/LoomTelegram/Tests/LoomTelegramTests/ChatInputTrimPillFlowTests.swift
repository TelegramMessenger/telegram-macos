import Foundation
import LoomCore
import XCTest

final class ChatInputTrimPillFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Stopped shows the 12 × 12 play image and the trimmed duration. Playing swaps to the 12 × 12 pause image and updates the displayed elapsed time. Stopping restores the play image and trimmed duration",
        "The expanded pill is 22 pt high and at least 63 pt wide. It centers the icon and duration as a group with 4 pt between them and at least 6 pt side padding",
        "The collapsed pill is 27 × 22, centers its image and hides the duration, including through playback updates. Expanding restores the current duration",
        "The visible duration uses one line of 13 pt semibold monospaced digits in the theme text color at 70% opacity",
        "The Play/Pause button exposes the displayed duration as its VoiceOver value when expanded and has no value when collapsed",
        "The image is decorative and the clear drawing has no focus or handlers competing with Play/Pause",
    ]

    private let hostOnlyBehaviors = [
        "The theme text color at 70% fills the play triangle at (1, 0), (1, 12), (11, 6) or the two 4 × 10 pause bars at (1, 1) and (7, 1)",
        "The scrubber rounds the stopped trim duration to nearest and floors nonnegative playback elapsed time from the trim start. It formats MM:SS or H:MM:SS and measures the text in the native theme font",
        "The parent centers the glass pill within the selected gap on backing pixels, collapses when the gap is less than expanded width plus 7 pt, and hides it in video mode or when the gap is under 27 pt. The glass has an 11 pt radius, a shadow and a border",
        "The native button scales on click and exposes Play or Pause to VoiceOver. It toggles the preview player, which pauses during playback and otherwise plays, seeking to trim start when at the end or before the trim",
    ]

    private func update(_ flow: ChatInputDrawingFlow, icon: String, text: String, width: CGFloat, iconX: Double, showText: Bool = true, color: String = "#1f2233b3") {
        let record: Value = .record(LoomRecord([
            "icon": .string(icon), "iconX": .double(iconX), "iconY": .double(5), "iconW": .double(12), "iconH": .double(12),
            "text": .string(text), "textX": .double(22), "textY": .double(3), "showText": .bool(showText),
            "color": .string(color), "w": .double(Double(width)), "h": .double(22),
        ]))
        flow.update(record, size: CGSize(width: width, height: 22))
        XCTAssertEqual(flow.runtime.value(of: "s"), record)
    }

    func testPlayPauseElapsedAndReturnToTrimmedDuration() throws {
        let flow = try ChatInputDrawingFlow("trimpill")
        let updates = [("chatTrim:101", "00:08"), ("chatTrim:102", "00:00"), ("chatTrim:102", "00:03"), ("chatTrim:103", "00:08")]
        for (image, time) in updates {
            update(flow, icon: image, text: time, width: 63, iconX: 6)
            let icon = try XCTUnwrap(flow.element("icon"))
            let duration = try XCTUnwrap(flow.element("duration"))
            XCTAssertEqual(icon.kind, .image, legacyBehaviors[0])
            XCTAssertEqual(icon.style.image, image, legacyBehaviors[0])
            XCTAssertEqual(duration.kind, .text, legacyBehaviors[0])
            XCTAssertEqual(duration.style.text, time, legacyBehaviors[0])
            XCTAssertEqual(flow.runtime.value(of: "accessibilityDuration"), .string(time), legacyBehaviors[4])
            XCTAssertEqual(flow.frameInRoot(icon), CGRect(x: 6, y: 5, width: 12, height: 12), legacyBehaviors[1])
            XCTAssertEqual(flow.frameInRoot(duration), CGRect(x: 22, y: 3, width: 35, height: 16), legacyBehaviors[1])
            XCTAssertEqual(flow.root.style.width, 63, legacyBehaviors[1])
            XCTAssertEqual(flow.root.style.height, 22, legacyBehaviors[1])
        }
        flow.assertDrawingOnly(legacyBehaviors[5])
    }

    func testCollapseDuringPlaybackAndExpandForAnHoursLongDuration() throws {
        let flow = try ChatInputDrawingFlow("trimpill")
        update(flow, icon: "chatTrim:101", text: "1:00:08", width: 77, iconX: 6)
        XCTAssertNotNil(flow.element("duration"), legacyBehaviors[2])

        update(flow, icon: "chatTrim:101", text: "1:00:08", width: 27, iconX: 7.5, showText: false)
        XCTAssertNil(flow.element("duration"), legacyBehaviors[2])
        XCTAssertEqual(flow.runtime.value(of: "accessibilityDuration"), .null, legacyBehaviors[4])
        update(flow, icon: "chatTrim:102", text: "00:04", width: 27, iconX: 7.5, showText: false)
        XCTAssertNil(flow.element("duration"), legacyBehaviors[2])
        XCTAssertEqual(flow.runtime.value(of: "accessibilityDuration"), .null, legacyBehaviors[4])
        let collapsed = try XCTUnwrap(flow.element("icon"))
        XCTAssertEqual(collapsed.style.image, "chatTrim:102", legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(collapsed), CGRect(x: 7.5, y: 5, width: 12, height: 12), legacyBehaviors[2])
        XCTAssertEqual(flow.root.style.width, 27, legacyBehaviors[2])
        XCTAssertEqual(flow.root.style.height, 22, legacyBehaviors[2])

        update(flow, icon: "chatTrim:102", text: "00:04", width: 63, iconX: 6)
        XCTAssertEqual(try XCTUnwrap(flow.element("duration")).style.text, "00:04", legacyBehaviors[2])
        XCTAssertEqual(flow.runtime.value(of: "accessibilityDuration"), .string("00:04"), legacyBehaviors[4])

        update(flow, icon: "chatTrim:103", text: "1:00:08", width: 77, iconX: 6, color: "#e1e2e3b3")
        let duration = try XCTUnwrap(flow.element("duration"))
        XCTAssertEqual(flow.root.style.width, 77, legacyBehaviors[1])
        XCTAssertEqual(flow.frameInRoot(duration), CGRect(x: 22, y: 3, width: 49, height: 16), legacyBehaviors[1])
        XCTAssertEqual(duration.style.text, "1:00:08", legacyBehaviors[0])
        XCTAssertEqual(duration.style.font.size, 13, legacyBehaviors[3])
        XCTAssertEqual(duration.style.font.weight, "semibold", legacyBehaviors[3])
        XCTAssertEqual(duration.style.font.digits, true, legacyBehaviors[3])
        XCTAssertEqual(duration.style.font.monospaced, false, legacyBehaviors[3])
        XCTAssertEqual(duration.style.lineLimit, 1, legacyBehaviors[3])
        XCTAssertEqual(duration.style.foreground, .rgba(0xe1e2_e3b3), legacyBehaviors[3])
    }

    func testExpandedDurationCanBeSpokenByVoiceOver() throws {
        let flow = try ChatInputDrawingFlow("trimpill")
        update(flow, icon: "chatTrim:101", text: "00:08", width: 63, iconX: 6)
        let duration = try XCTUnwrap(flow.element("duration"))
        XCTAssertEqual(duration.style.text, "00:08", legacyBehaviors[0])

        let spokenDuration = flow.runtime.value(of: "accessibilityDuration")?.asString
        XCTAssertEqual(spokenDuration, "00:08", legacyBehaviors[4])
        XCTAssertEqual(flow.root.style.accessibilityRole, "none", legacyBehaviors[5])
    }
}
