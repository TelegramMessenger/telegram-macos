@testable import FoundationUtils
#if os(Windows)
import PlatformWindows
import WinSDK
#endif
import XCTest

final class DateAndMessageTests: XCTestCase {
    #if os(Windows)
    override class func setUp() {
        super.setUp()
        WindowsTimeZone.start()
    }
    #endif

    override func tearDown() {
        DateUtils.setDateLocalizationFunc { _ in nil }
        super.tearDown()
    }

    private func noon(_ year: Int32, _ month: Int32, _ day: Int32) -> (time: time_t, parts: tm) {
        var parts = tm()
        (parts.tm_year, parts.tm_mon, parts.tm_mday, parts.tm_hour, parts.tm_min, parts.tm_isdst) = (year, month, day, 12, 5, -1)
        return (mktime(&parts), parts)
    }

    func testDatesNameNearDaysAndNumberFarOnes() throws {
        DateUtils.setDateLocalizationFunc { "<\($0)>" }
        var now = time(nil)
        let today = try XCTUnwrap(localtime(&now)).pointee
        func timestamp(daysAgo days: Int32) -> Int32 { Int32(noon(today.tm_year, today.tm_mon, today.tm_mday - days).time) }
        let clock = DateUtils.uses12hFormat() ? "12:05 PM" : "12:05"
        XCTAssertEqual(DateUtils.string(forMessageListDate: timestamp(daysAgo: 0)), clock)
        XCTAssertEqual(DateUtils.string(forLastSeen: timestamp(daysAgo: 0)), "<Time.today> <Time.at> \(clock)")
        XCTAssertEqual(DateUtils.string(forLastSeen: timestamp(daysAgo: 1)), "<Time.yesterday> <Time.at> \(clock)")
        let names = (1 ... 6).map { DateUtils.string(forMessageListDate: timestamp(daysAgo: $0)) }
        XCTAssertEqual(Set(names).count, 6)
        XCTAssertTrue(names.allSatisfy { $0.hasPrefix("<Weekday.Short") })
        let separator = DateUtils.dateSeparator(), old = timestamp(daysAgo: 800)
        let parts = noon(today.tm_year, today.tm_mon, today.tm_mday - 800).parts, day = Int(parts.tm_mday), month = Int(parts.tm_mon + 1)
        let fields = DateUtils.string(forMessageListDate: old).components(separatedBy: separator).compactMap { Int($0) }
        XCTAssertEqual(Array(fields.prefix(2)), DateUtils.monthFirst() ? [month, day] : [day, month])
        XCTAssertEqual(DateUtils.string(forLastSeen: old), DateUtils.string(forMessageListDate: old))
    }

    func testDatesNameNearDaysAcrossNewYear() {
        DateUtils.setDateLocalizationFunc { "<\($0)>" }
        func time(_ year: Int32, _ month: Int32, _ day: Int32) -> time_t { noon(year - 1900, month - 1, day).time }
        let clock = DateUtils.uses12hFormat() ? "12:05 PM" : "12:05"
        for year in [2025, 2027, 2029] as [Int32] {
            let now = time(year, 1, 1), eve = Int32(time(year - 1, 12, 31))
            XCTAssertEqual(DateUtils.string(forLastSeen: eve, now: now), "<Time.yesterday> <Time.at> \(clock)")
            XCTAssertEqual(DateUtils.string(forRelativeLastSeen: eve, now: now), "<Time.yesterday> <Time.at> \(clock)")
            let names = (26 ... 31).map { DateUtils.string(forMessageListDate: Int32(time(year - 1, 12, $0)), now: now) }
            XCTAssertEqual(Set(names).count, 6)
            XCTAssertTrue(names.allSatisfy { $0.hasPrefix("<Weekday.Short") })
            for old in [Int32(time(year - 1, 12, 25)), Int32(time(year - 1, 1, 1)), Int32(time(year - 2, 12, 31))] {
                XCTAssertFalse(DateUtils.string(forMessageListDate: old, now: now).contains("<"))
                XCTAssertFalse(DateUtils.string(forLastSeen: old, now: now).contains("<"))
            }
        }
    }

    func testTheLocalDayChangesAtMidnightOfTheZone() throws {
        #if os(Windows)
        let zones = [TimeZone.current.identifier]
        #else
        let zones = ["Africa/Cairo", "America/New_York", "Asia/Kathmandu", "Europe/London", "Pacific/Apia"], former = ProcessInfo.processInfo.environment["TZ"]
        defer {
            if let former { setenv("TZ", former, 1) } else { unsetenv("TZ") }
            tzset()
        }
        #endif
        for zone in zones {
            #if !os(Windows)
            setenv("TZ", zone, 1)
            tzset()
            #endif
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            for noon in stride(from: 1_767_268_800, to: 1_798_761_600, by: 86_400) {
                let midnight = Int32(calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(noon))).timeIntervalSince1970)
                for timestamp in [midnight - 1, midnight] {
                    let day = DateUtils.localTime(timestamp), parts = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
                    XCTAssertEqual([Int(day.tm_year) + 1900, Int(day.tm_mon) + 1, Int(day.tm_mday)], [parts.year, parts.month, parts.day], "\(zone) \(timestamp)")
                }
            }
            XCTAssertEqual([Int32.min, -86_400, 86_400, .max].map { DateUtils.localTime($0).tm_year + 1900 }, [1901, 1969, 1970, 2038], zone)
        }
    }

    #if os(Windows)
    func testOldDatesFollowTheClockOfTheirYear() throws {
        var zone = DYNAMIC_TIME_ZONE_INFORMATION(), index: DWORD = 0, calendar = Calendar(identifier: .gregorian)
        func name() -> [UInt16] { Mirror(reflecting: zone.TimeZoneKeyName).children.compactMap { $0.value as? UInt16 } }
        while !name().starts(with: Array("Russian Standard Time".utf16)) {
            guard EnumDynamicTimeZoneInformation(index, &zone) == 0 else { throw XCTSkip("Windows has no Moscow time") }
            index += 1
        }
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Moscow"))
        for timestamp in stride(from: time_t(1_375_315_200), to: 1_798_761_600, by: 100_801) {
            let date = Date(timeIntervalSince1970: TimeInterval(timestamp)), local = DateUtils.local(timestamp, in: zone)
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            let expected = [parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second, parts.weekday, calendar.ordinality(of: .day, in: .year, for: date)]
            let fields = [local.tm_year + 1900, local.tm_mon + 1, local.tm_mday, local.tm_hour, local.tm_min, local.tm_sec, local.tm_wday + 1, local.tm_yday + 1]
            XCTAssertEqual(fields.map { Int($0) }, expected, "\(date)")
        }
        let flight = DateUtils.local(-275_227_200, in: zone)
        XCTAssertEqual([flight.tm_year, flight.tm_mon, flight.tm_mday, flight.tm_wday, flight.tm_yday], [61, 3, 12, 3, 101])
    }

    func testAnUnknownZoneAndExtremeDatesFallBackToUTC() {
        let utc = DateUtils.local(1_404_216_000, in: DYNAMIC_TIME_ZONE_INFORMATION())
        XCTAssertEqual([utc.tm_year, utc.tm_mon, utc.tm_mday, utc.tm_hour, utc.tm_min], [114, 6, 1, 12, 0])
        XCTAssertEqual([time_t.min, .max].map { DateUtils.local($0).tm_year + 1900 }, [1601, 30828])
    }
    #endif

    func testALongMessageBreaksAtTheBestPlaceAndLosesNothing() {
        XCTAssertEqual(cut_long_message("short", 10), ["short"])
        XCTAssertEqual(cut_long_message("", 10), [""])
        XCTAssertEqual(cut_long_message("aa\n\nbb\ncc dd", 10), ["aa\n\n", "bb\ncc dd"])
        XCTAssertEqual(cut_long_message("aaaa\nbb cc dd", 10), ["aaaa\n", "bb cc dd"])
        XCTAssertEqual(cut_long_message("aaaa bb ccccc", 10), ["aaaa bb ", "ccccc"])
        XCTAssertEqual(cut_long_message("aaaaaaaaaaaa", 5), ["aaaaa", "aaaaa", "aa"])
        XCTAssertEqual(cut_long_message("aaaa😀bbbb", 5), ["aaaa", "😀bbb", "b"])
        XCTAssertEqual(cut_long_message("👨‍👩‍👧👨‍👩‍👧", 10), ["👨‍👩‍👧", "👨‍👩‍👧"])
    }

    func testKeepsTheLastPartWhenItFitsExactly() {
        let limit = 4096
        let text = String(repeating: "a", count: limit - 4) + " \u{1f600}b"
        let first = String(repeating: "a", count: limit - 2) + "\n\n"
        XCTAssertEqual(cut_long_message(text, limit), [text])
        XCTAssertEqual(cut_long_message(first + text, limit), [first, text])
        XCTAssertEqual(cut_long_message(text + "c", limit), [String(repeating: "a", count: limit - 4) + " ", "\u{1f600}bc"])
    }

    private func referenceParts(_ message: String, _ limit: Int) -> [String] {
        let text = NSString(string: message)
        if text.length < limit { return [message] }
        var parts: [String] = [], start = 0
        while start < text.length {
            let chunk = NSString(string: text.substring(with: NSRange(location: start, length: min(limit, text.length - start))))
            var index = chunk.length
            if start + index < text.length {
                func cut(_ matches: (Int) -> Bool) -> Int? { stride(from: chunk.length, to: 0, by: -1).first(where: matches) }
                func isIn(_ set: CharacterSet) -> (Int) -> Bool { { chunk.substring(with: NSRange(location: $0 - 1, length: 1)).rangeOfCharacter(from: set) != nil } }
                index = cut { chunk.substring(with: NSRange(location: max(0, $0 - 2), length: 2)) == "\n\n" } ?? cut(isIn(.newlines)) ?? cut(isIn(.whitespaces)) ?? index
            }
            parts.append(chunk.substring(to: index))
            start += index
        }
        return parts
    }

    func testPartsMatchTheReference() {
        let alphabet = ["a", "б", " ", "\n", "\n\n", "\t", "\u{2028}", "\u{a0}", "\r\n", "x", "y"]
        var random = SystemRandomNumberGenerator()
        for index in 0 ..< 4000 {
            let limit = [2, 3, 7, 16][index % 4], text = (0 ..< Int.random(in: 0 ... 60, using: &random)).map { _ in alphabet.randomElement(using: &random)! }.joined()
            XCTAssertEqual(cut_long_message(text, limit), referenceParts(text, limit), text.debugDescription)
        }
        let emoji = String(repeating: "👩\u{200d}🚀🇳🇴ab", count: 900), parts = cut_long_message(emoji, 4096)
        XCTAssertEqual(parts.joined(), emoji)
        XCTAssertFalse(parts.joined().contains("\u{fffd}"))
        XCTAssertLessThanOrEqual(parts.map(\.utf16.count).max() ?? 0, 4096)
    }

    func testSunTimesMatchTheFormerCode() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0)), epoch = 946_684_800.0 - 86_400
        for (day, latitude, longitude, rise, set) in [
            (9855, 52.52, 13.405, 7.268085935, 14.929201887), (9669, 69.65, 18.96, -1.233714024, 22.766285976), (9852, 69.65, 18.96, 10.703325735, 10.703325735),
            (8826, -33.87, 151.21, -4.294915454, 8.549847640), (13899, 64.15, -21.94, 10.736307675, 16.546725845), (-10956, 40.71, -74.01, 12.334727781, 21.653449248),
            (9763, -54.8, -68.3, 10.301449530, 22.548294987), (9317, 90, 0, 0.075097229, 24.075097229), (9795, 25.2, -179.99, 18.063298286, 29.402544253),
        ] as [(Int, Double, Double, Double, Double)] {
            let midnight = Date(timeIntervalSince1970: epoch + Double(day) * 86_400), sun = try XCTUnwrap(SunTimes(date: midnight, timeZone: utc, latitude: latitude, longitude: longitude))
            XCTAssertEqual(sun.sunrise.timeIntervalSince(midnight) / 3600, rise, accuracy: 1e-6, "\(day)")
            XCTAssertEqual(sun.sunset.timeIntervalSince(midnight) / 3600, set, accuracy: 1e-6, "\(day)")
        }
    }

    func testSunTimesOfKnownPlaces() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0)), day = Date(timeIntervalSince1970: 1_782_043_200)
        let london = try XCTUnwrap(SunTimes(date: day, timeZone: utc, latitude: 51.5074, longitude: -0.1278))
        XCTAssertEqual(london.sunrise.timeIntervalSince(day) / 60, -12 * 60 + 3 * 60 + 43, accuracy: 3)
        XCTAssertEqual(london.sunset.timeIntervalSince(day) / 60, -12 * 60 + 20 * 60 + 21, accuracy: 3)
        let polar = try XCTUnwrap(SunTimes(date: day, timeZone: utc, latitude: 80, longitude: 15))
        XCTAssertEqual(polar.sunset.timeIntervalSince(polar.sunrise), 24 * 3600, accuracy: 1)
    }

    func testAYouTubeLinkStartsWhereItSays() {
        func start(_ time: String, embed: String = "https://www.youtube.com/embed/a-B_1?rel=0") -> TimeInterval {
            youtubeStartTime(embedLink: embed, originalLink: "https://youtu.be/a-B_1?si=x&t=\(time)")
        }
        XCTAssertEqual(["90", "90s", "1m30s", "1h2m3s", "1m30", "x", "-5", "inf"].map { start($0) }, [90, 90, 90, 3723, 90, 0, 0, 0])
        XCTAssertEqual(start("90", embed: "https://vimeo.com/1"), 0)
        XCTAssertEqual(start("90", embed: "https://youtu.be/a/b"), 0)
        XCTAssertEqual(youtubeStartTime(embedLink: "https://youtu.be/a", originalLink: "https://youtu.be/a"), 0)
    }
}
