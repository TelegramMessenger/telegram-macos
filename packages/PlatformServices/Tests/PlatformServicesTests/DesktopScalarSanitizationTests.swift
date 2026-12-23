import Foundation
import PlatformServices
import XCTest

final class DesktopScalarSanitizationTests: XCTestCase {
    private final class DummySound: PlatformSound {
        var volume: Float = 1
        func play() -> Bool { true }
        func stop() -> Bool { true }
    }

    func testDesktopFeedbackDefaultValidatorRejectsCombiningMarkNul() {
        var requested: [String] = []
        let feedback = DesktopFeedback<Int>(
            defaultCursor: 0,
            mapCursor: { _ in 0 },
            applyCursor: { _ in },
            setCursorVisible: { _ in },
            isAudible: { _ in true },
            beep: {},
            playSystemSound: { _ in true },
            makeNamedSound: { requested.append($0); return DummySound() },
            makeFileSound: { _, _ in DummySound() },
            makeDataSound: { _ in DummySound() }
        )
        XCTAssertNil(feedback.sound(named: "bell\0\u{0301}"))
        XCTAssertNotNil(feedback.sound(named: "bell"))
        XCTAssertEqual(requested, ["bell"])
    }

    func testDesktopSharingStripsCombiningMarkNulAndRejectsNulFileURL() {
        let nulURL = URL(fileURLWithPath: "/tmp/a\0\u{0301}.txt")
        let cleanURL = URL(fileURLWithPath: "/tmp/clean.txt")
        let sanitized = DesktopSharing.sanitize([
            .text("H\0\u{0301}i"),
            .file(nulURL),
            .file(cleanURL),
        ])
        XCTAssertEqual(sanitized, [
            .text("H\u{0301}i"),
            .file(cleanURL),
        ])
        XCTAssertFalse(DesktopSharing.sanitize([.text("\0\u{0301}")]).contains { item in
            if case let .text(value) = item { return value.utf8.contains(0) }
            return false
        })
    }
}
