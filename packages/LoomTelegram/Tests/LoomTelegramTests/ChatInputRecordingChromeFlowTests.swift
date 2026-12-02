import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatInputRecordingChromeFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatRecorderRoundButton and the recording delete button: ImageButton.setGlassEffect(size: 40 x 40) is a LiquidGlassView capsule (radius 999, shadow, border, interactive press stretch) centred in the button, with the icon centred above it",
        "setGlassEffectHidden hides only the glass; the icon stays",
        "ChatRecorderLockControl: a 40 pt wide LiquidGlassView (radius min(40, height) / 2, shadow, border) centred horizontally and as tall as the control, under the LockWait / Lock Lottie players (40 x 40, 5 * (1 - lockness) pt down)",
        "The lock idle player shows only while lockness is 0; the locking player shows the scrubbed Lock frame otherwise",
        "The bot menu Lottie (30 x 30) sits 5 pt from the leading edge with a title, centred without one, above the accent fill",
        "Slow mode in boost mode is white monospaced text on a premium-tinted (0x976FFF) interactive glass capsule as wide as the button",
    ]

    private func field(_ value: Value?, _ key: String) -> Value? {
        guard case let .record(record)? = value else { return nil }
        return record[key]
    }

    private func round(glass: Bool) -> Value {
        .record(LoomRecord([
            "icon": .string("chatRecRound:1"), "x": .double(5), "y": .double(5), "iconW": .double(30), "iconH": .double(30),
            "w": .double(40), "h": .double(40), "gx": .double(0), "gy": .double(0), "gw": .double(40), "gh": .double(40), "glass": .bool(glass),
        ]))
    }

    func testRoundButtonDrawsGlassUnderIcon() throws {
        let flow = try ChatInputDrawingFlow("recording.round")
        flow.update(round(glass: true), size: CGSize(width: 40, height: 40))
        let glass = try XCTUnwrap(flow.element("round.glass"), legacyBehaviors[0])
        XCTAssertEqual(flow.frameInRoot(glass), CGRect(x: 0, y: 0, width: 40, height: 40), legacyBehaviors[0])
        XCTAssertEqual(field(glass.style.backdrop, "material")?.asString, "glass", legacyBehaviors[0])
        XCTAssertEqual(field(glass.style.backdrop, "interactive")?.isTruthy, true, legacyBehaviors[0])
        XCTAssertEqual(field(glass.style.backdrop, "shadow")?.isTruthy, true, legacyBehaviors[0])
        XCTAssertEqual(field(glass.style.backdrop, "border")?.isTruthy, true, legacyBehaviors[0])
        let icon = try XCTUnwrap(flow.element("round.icon"), legacyBehaviors[0])
        XCTAssertEqual(flow.frameInRoot(icon), CGRect(x: 5, y: 5, width: 30, height: 30), legacyBehaviors[0])
        flow.assertDrawingOnly(legacyBehaviors[0])
    }

    func testRoundButtonGlassCanHideAlone() throws {
        let flow = try ChatInputDrawingFlow("recording.round")
        flow.update(round(glass: false), size: CGSize(width: 40, height: 40))
        XCTAssertNil(flow.element("round.glass"), legacyBehaviors[1])
        XCTAssertNotNil(flow.element("round.icon"), legacyBehaviors[1])
    }

    private func lock(height: CGFloat, lockness: CGFloat) -> Value {
        .record(LoomRecord([
            "w": .double(40), "h": .double(Double(height)), "gx": .double(0), "gw": .double(40),
            "ax": .double(0), "ay": .double(Double((min(height, 40) - 40) / 2 + 5 * (1 - lockness))), "aw": .double(40), "ah": .double(40),
            "idle": .bool(lockness <= 0), "motion": .double(0),
        ]))
    }

    func testLockDrawsGlassAndHostsLottie() throws {
        let flow = try ChatInputDrawingFlow("recording.lock")
        flow.update(lock(height: 50, lockness: 0), size: CGSize(width: 40, height: 50))
        let glass = try XCTUnwrap(flow.element("lock.glass"), legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(glass), CGRect(x: 0, y: 0, width: 40, height: 50), legacyBehaviors[2])
        XCTAssertEqual(field(glass.style.backdrop, "material")?.asString, "glass", legacyBehaviors[2])
        let idle = try XCTUnwrap(flow.element("lock.idle"), legacyBehaviors[2])
        XCTAssertEqual(idle.kind, .media, legacyBehaviors[2])
        XCTAssertEqual(idle.style.image, "recording:lock:idle", legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(idle), CGRect(x: 0, y: 5, width: 40, height: 40), legacyBehaviors[2])
        XCTAssertFalse(idle.style.hidden, legacyBehaviors[3])
        let locking = try XCTUnwrap(flow.element("lock.locking"), legacyBehaviors[3])
        XCTAssertTrue(locking.style.hidden, legacyBehaviors[3])

        flow.update(lock(height: 45, lockness: 0.5), size: CGSize(width: 40, height: 45))
        XCTAssertEqual(flow.frameInRoot(try XCTUnwrap(flow.element("lock.glass"))), CGRect(x: 0, y: 0, width: 40, height: 45), legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(try XCTUnwrap(flow.element("lock.locking"))).minY, 2.5, legacyBehaviors[2])
        XCTAssertTrue(try XCTUnwrap(flow.element("lock.idle")).style.hidden, legacyBehaviors[3])
        XCTAssertFalse(try XCTUnwrap(flow.element("lock.locking")).style.hidden, legacyBehaviors[3])
    }

    func testBotMenuHostsLottieAtLegacyFrame() throws {
        let flow = try ChatInputDrawingFlow("botmenu")
        flow.update(.record(LoomRecord([
            "w": .double(40), "h": .double(40), "fx": .double(3), "fy": .double(3), "fw": .double(34), "fh": .double(34),
            "fill": .string("accent"), "title": .string(""), "fg": .string("white"), "tx": .double(38), "ty": .double(0),
            "motion": .record(LoomRecord(["duration": .double(0)])),
            "lottie": .bool(true), "ax": .double(5), "ay": .double(5), "aw": .double(30), "ah": .double(30),
        ])), size: CGSize(width: 40, height: 40))
        let lottie = try XCTUnwrap(flow.element("lottie"), legacyBehaviors[4])
        XCTAssertEqual(lottie.kind, .media, legacyBehaviors[4])
        XCTAssertEqual(lottie.style.image, "botmenu:lottie", legacyBehaviors[4])
        XCTAssertEqual(flow.frameInRoot(lottie), CGRect(x: 5, y: 5, width: 30, height: 30), legacyBehaviors[4])
    }

    func testBoostSlowModeDrawsTintedGlass() throws {
        let flow = try ChatInputDrawingFlow("sendcluster")
        func part(_ built: Bool, _ extra: [String: Value] = [:]) -> Value {
            var fields: [String: Value] = [
                "built": .bool(built), "on": .bool(built), "x": .double(0), "y": .double(0), "w": .double(60), "h": .double(40), "pressed": .bool(false), "mirror": .bool(false),
                "fo": .list([.double(1), .double(1)]), "fd": .double(0.01), "fs": .double(0), "bs": .list([.double(1), .double(1)]), "bt": .list([.double(0), .double(1)]), "bd": .double(0.01), "bsince": .double(0),
            ]
            for (k, v) in extra { fields[k] = v }
            return .record(LoomRecord(fields))
        }
        let tint: Value = .list([.double(0x97 / 255.0), .double(0x6F / 255.0), .double(1), .double(1)])
        let slow = part(true, ["text": .string("0:42"), "color": .string("#FFFFFFFF"), "tx": .double(10), "ty": .double(12), "boost": .bool(true), "tint": tint])
        XCTAssertTrue(flow.runtime.handle("cluster", [.record(LoomRecord(["w": .double(60), "h": .double(40), "pressSpring": .double(0.6), "doc": .bool(false)]))]))
        XCTAssertTrue(flow.runtime.handle("parts", [part(false), part(false), part(false), part(false), slow]))
        flow.layout(size: CGSize(width: 60, height: 40))
        let glass = try XCTUnwrap(flow.element("slow.glass"), legacyBehaviors[5])
        XCTAssertEqual(flow.frameInRoot(glass), CGRect(x: 0, y: 0, width: 60, height: 40), legacyBehaviors[5])
        XCTAssertEqual(field(glass.style.backdrop, "tint"), tint, legacyBehaviors[5])
        XCTAssertEqual(field(glass.style.backdrop, "interactive")?.isTruthy, true, legacyBehaviors[5])
        XCTAssertNotNil(flow.element("timer"), legacyBehaviors[5])

        let plain = part(true, ["text": .string("0:42"), "color": .string("text"), "tx": .double(10), "ty": .double(12), "boost": .bool(false), "tint": .list([])])
        XCTAssertTrue(flow.runtime.handle("parts", [part(false), part(false), part(false), part(false), plain]))
        flow.layout(size: CGSize(width: 60, height: 40))
        XCTAssertNil(flow.element("slow.glass"), legacyBehaviors[5])
    }
}
