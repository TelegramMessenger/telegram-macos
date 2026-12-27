import Foundation
import LocalizedDateFormatting
import PlatformServices
import XCTest

func shortTimeReference(_ zone: TimeZone) -> DateFormatter {
    let reference = DateFormatter()
    reference.locale = SystemLanguage.formats
    reference.timeStyle = .short
    reference.timeZone = zone
    #if !canImport(Darwin)
    reference.dateFormat = reference.dateFormat.replacingOccurrences(of: "\u{202F}", with: "\u{A0}")
    #endif
    return reference
}

final class FormatterCacheTests: XCTestCase {
    func testShortTimestampKeepsTheSuppliedWallTimeWhenTheDefaultZoneChanges() {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        let reference = shortTimeReference(TimeZone(secondsFromGMT: 0)!), instant = Date(timeIntervalSince1970: 1_800_000_000)
        for identifier in ["UTC", "America/Los_Angeles", "Pacific/Chatham", "Asia/Dubai"] {
            NSTimeZone.default = TimeZone(identifier: identifier)!
            for minute in [0, 1, 719, 720, 754, 1439] {
                let date = Date(timeIntervalSinceReferenceDate: Double(minute * 60))
                let actual = LocalizedDateFormatting.stringForShortTimestamp(hours: Int32(minute / 60), minutes: Int32(minute % 60))
                XCTAssertEqual(actual, reference.string(from: date), identifier)
            }
            let cached = FormatterCache.dateFormatter("reference") { $0.timeStyle = .short }
            XCTAssertEqual(cached.string(from: instant), shortTimeReference(NSTimeZone.default).string(from: instant), identifier)
        }
    }

    func testInvalidationDuringConfigurationReleasesTheStaleFormatter() {
        for name in [NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange] {
            weak var stale: DateFormatter?
            autoreleasepool {
                let formatter = FormatterCache.dateFormatter(name.rawValue) { formatter in
                    formatter.dateFormat = "HH:mm"
                    NotificationCenter.default.post(name: name, object: nil)
                }
                stale = formatter
            }
            XCTAssertNil(stale)
            let fresh = FormatterCache.dateFormatter(name.rawValue) { $0.dateFormat = "HH:mm:ss" }
            XCTAssertEqual(fresh.dateFormat, "HH:mm:ss")
            XCTAssertTrue(fresh === FormatterCache.dateFormatter(name.rawValue) { _ in XCTFail() })
        }
    }

    func testLastSlotKeepsTheFirstCompletedFormatter() {
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        weak var first: DateFormatter?
        autoreleasepool {
            first = FormatterCache.dateFormatter("first") { _ in }
            for i in 1..<63 { _ = FormatterCache.dateFormatter("slot-\(i)") { _ in } }
        }
        var completed: DateFormatter?
        let result = FormatterCache.dateFormatter("last") { _ in
            completed = FormatterCache.dateFormatter("last") { $0.dateStyle = .long }
        }
        XCTAssertTrue(result === completed)
        XCTAssertNotNil(first)
        _ = FormatterCache.dateFormatter("overflow") { _ in }
        XCTAssertNil(first)
    }
}
