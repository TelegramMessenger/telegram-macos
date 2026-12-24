import XCTest
@testable import PlatformServices

final class PlatformAuxiliaryWindowTests: XCTestCase {
    private final class Event: PlatformInputEvent {
        let kind = PlatformEventKind.mouseUp
        let timestamp: TimeInterval = 0
        let hostWindow: PlatformWindow? = nil
        let clickCount = 1, stage = 0
        let isARepeat = false, hasPreciseScrollingDeltas = false
        let characters: String? = nil, charactersIgnoringModifiers: String? = nil
        let keyPress: UInt16? = nil
        let modifiers = PlatformModifierFlags()
        let locationInWindow = CGPoint.zero
        let scrollPhase = PlatformScrollPhase.none, momentumScrollPhase = PlatformScrollPhase.none
        let scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0, deltaX: CGFloat = 0, deltaY: CGFloat = 0
        func removingModifiers(_ removed: PlatformModifierFlags) -> PlatformInputEvent? { nil }
    }

    func testAPlatformWithoutWindowsOrFieldsOffersNone() {
        let application = Platform.headless().application
        for kind in [PlatformAuxiliaryWindowKind.panel, .dialog, .window, .effect] {
            XCTAssertNil(application.makeAuxiliaryWindow(kind, contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), title: "Title"))
        }
        XCTAssertNil(application.makeTypedField(label: "Phrase", rule: PlatformTypedTextRule(limit: 10)) { _ in XCTFail("typed") })
    }

    func testTypedTextRuleCountsUTF16AndRefusesLineBreaks() {
        let rule = PlatformTypedTextRule(limit: 5)
        XCTAssertTrue(rule.allows("cde", replacing: 0, in: "ab"))
        XCTAssertFalse(rule.allows("cdef", replacing: 0, in: "ab"))
        XCTAssertTrue(rule.allows("cdef", replacing: 1, in: "ab"))
        XCTAssertTrue(rule.allows("", replacing: 2, in: "ab"))
        XCTAssertFalse(rule.allows(nil, replacing: 0, in: "ab"))
        for line in ["c\n", "\r", "\u{2028}", "\u{85}"] { XCTAssertFalse(rule.allows(line, replacing: 0, in: "ab")) }
        XCTAssertFalse(rule.allows("\u{1F600}\u{1F600}", replacing: 0, in: "ab"))
        XCTAssertTrue(rule.allows("\u{1F600}", replacing: 0, in: "ab"))
    }

    func testEventsAreNotFromHardwareUnlessThePlatformSaysSo() {
        XCTAssertFalse(Event().isFromHardware)
    }
}
