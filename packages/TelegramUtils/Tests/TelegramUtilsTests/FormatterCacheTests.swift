import Foundation
import LocalizedDateFormatting
import PlatformServices
import XCTest

final class FormatterCacheTests: XCTestCase {
    func testShortTimestampKeepsTheSuppliedWallTimeWhenTheDefaultZoneChanges() {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        let reference = DateFormatter()
        reference.locale = SystemLanguage.formats
        reference.timeStyle = .short
        reference.timeZone = TimeZone(secondsFromGMT: 0)
        for identifier in ["UTC", "America/Los_Angeles", "Pacific/Chatham", "Asia/Dubai"] {
            NSTimeZone.default = TimeZone(identifier: identifier)!
            for minute in [0, 1, 719, 720, 754, 1439] {
                let date = Date(timeIntervalSinceReferenceDate: Double(minute * 60))
                let actual = LocalizedDateFormatting.stringForShortTimestamp(hours: Int32(minute / 60), minutes: Int32(minute % 60))
                XCTAssertEqual(actual, reference.string(from: date), identifier)
            }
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

    #if os(macOS)
    func testTemplatesHaveBoundedRetainedAllocations() {
        func fill(_ range: Range<Int>) -> Int {
            autoreleasepool {
                range.reduce(0) { count, i in
                    count + (FormatterCache.dateFormat(fromTemplate: "MdY'entry\(i)'") == nil ? 0 : 1)
                }
            }
        }
        XCTAssertEqual(fill(0..<256), 256)
        var before = malloc_statistics_t(), after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        let count = fill(256..<2304)
        malloc_zone_statistics(nil, &after)
        XCTAssertEqual(count, 2048)
        XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), 512)
    }
    #endif

    func testMatchesFoundationAcrossTimeZones() {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        for identifier in ["UTC", "America/Los_Angeles", "Asia/Dubai"] {
            NSTimeZone.default = TimeZone(identifier: identifier)!
            let reference = DateFormatter()
            reference.locale = SystemLanguage.formats
            reference.timeStyle = .short
            let date = Date(timeIntervalSince1970: 1_800_000_000)
            let formatter = FormatterCache.dateFormatter("reference") { $0.timeStyle = .short }
            XCTAssertEqual(formatter.string(from: date), reference.string(from: date))
            for template in ["MdY", "jmm", "EEEE"] {
                XCTAssertEqual(FormatterCache.dateFormat(fromTemplate: template), DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: SystemLanguage.formats))
            }
        }
    }
}
