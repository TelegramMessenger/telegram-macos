import Foundation
import PlatformServices
import XCTest

final class DesktopScalarSanitizationTests: XCTestCase {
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
