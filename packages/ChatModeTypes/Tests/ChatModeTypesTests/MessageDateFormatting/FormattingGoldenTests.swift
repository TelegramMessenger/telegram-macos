import Foundation
import ChatModeTypes
import XCTest
import TelegramCore
import FoundationUtils
import TelegramTheme
import LoomUI; import Colors
import ColorPalette
import ThemeSettings
@testable import TelegramUtils

final class FormattingGoldenTests: XCTestCase {
    private static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("FormattingGolden.txt")

    private struct Probe {
        let name: String
        let inputs: [String]
        let run: (Int) -> String
    }

    private static let timestamps: [Int32] = [0, 86_399, 946_684_800, 1_234_567_890, 1_500_000_000, 1_600_000_000, 1_700_000_000, 1_609_459_199, 1_640_995_200]

    private func probes() -> [Probe] {
        let stamps = FormattingGoldenTests.timestamps
        let pairs: [(Int32, Int32)] = [(0, 0), (9, 5), (12, 0), (13, 30), (23, 59)]
        let days: [(Int32, Int32, Int32)] = [(1, 0, 70), (29, 1, 100), (31, 11, 120), (15, 6, 99)]
        let durations: [Int32] = [0, 1, 59, 60, 61, 3599, 3600, 3661, 86_399, 86_400, 90_061, 604_800, 2_678_400]
        let birthdays: [(Int, Int, Int?)] = [(1, 1, nil), (29, 2, 2000), (29, 2, 2001), (31, 12, 1990), (15, 6, nil), (31, 4, nil)]
        let ttls: [Int] = [0, 5, 60, 3600, 86_400, 604_800, 2_678_400, 31_536_000]
        var result: [Probe] = []
        result.append(Probe(name: "stringForTimestamp", inputs: days.map { "\($0)" }) { i in stringForTimestamp(day: days[i].0, month: days[i].1, year: days[i].2) })
        result.append(Probe(name: "stringForTime", inputs: pairs.map { "\($0)" }) { i in stringForTime(hours: pairs[i].0, minutes: pairs[i].1) })
        result.append(Probe(name: "stringForShortTimestamp", inputs: pairs.map { "\($0)" }) { i in stringForShortTimestamp(hours: pairs[i].0, minutes: pairs[i].1) })
        result.append(Probe(name: "stringForDuration", inputs: durations.map { "\($0)" }) { i in stringForDuration(durations[i]) })
        result.append(Probe(name: "stringForFullDate", inputs: stamps.map { "\($0)" }) { i in stringForFullDate(timestamp: stamps[i]) })
        result.append(Probe(name: "stringForDate", inputs: stamps.map { "\($0)" }) { i in stringForDate(timestamp: stamps[i]) })
        result.append(Probe(name: "stringForMediumDate", inputs: stamps.map { "\($0)" }) { i in stringForMediumDate(timestamp: stamps[i]) })
        result.append(Probe(name: "stringForRelativeSymbolicTimestamp", inputs: stamps.map { "\($0)" }) { i in stringForRelativeSymbolicTimestamp(relativeTimestamp: stamps[i], relativeTo: stamps[i] + 5000, medium: i % 2 == 0) })
        result.append(Probe(name: "formatBirthdayToString", inputs: birthdays.map { "\($0)" }) { i in formatBirthdayToString(day: birthdays[i].0, month: birthdays[i].1, year: birthdays[i].2) ?? "nil" })
        result.append(Probe(name: "DateSelectorUtil.formatDay", inputs: stamps.map { "\($0)" }) { i in DateSelectorUtil.formatDay(Date(timeIntervalSince1970: TimeInterval(stamps[i]))) })
        result.append(Probe(name: "DateSelectorUtil.shortFormatTime", inputs: stamps.map { "\($0)" }) { i in DateSelectorUtil.shortFormatTime(Date(timeIntervalSince1970: TimeInterval(stamps[i]))) })
        result.append(Probe(name: "autoremoveLocalized", inputs: ttls.map { "\($0)" }) { i in autoremoveLocalized(ttls[i]) })
        result.append(Probe(name: "timeIntervalString", inputs: ttls.map { "\($0)" }) { i in timeIntervalString(ttls[i]) })
        result.append(Probe(name: "timerText", inputs: durations.map { "\($0)" }) { i in timerText(Int(durations[i])) })
        let formats: [MessageTextEntityType.DateTimeFormat] = DateTimeEntityFormatGolden.formats
        result.append(Probe(name: "formatDateTimeEntity", inputs: formats.indices.flatMap { f in stamps.map { "\(f):\($0)" } }) { i in formatDateTimeEntity(format: formats[i / stamps.count], date: stamps[i % stamps.count]) })
        return result
    }

    override class func setUp() {
        super.setUp()
        UserDefaults.standard.setVolatileDomain(["AppleLocale": "en_GB@rg=aezzzz"], forName: UserDefaults.argumentDomain)
        let pixel = LoomBitmap.image([0, 0, 0, 0], width: 1, height: 1, bytesPerRow: 4, space: LoomRasterSpace.sRGB)!
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(pixel, size: CGSize(width: 1, height: 1)) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        updateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper()))
    }

    private func render() -> [String] {
        var lines: [String] = []
        for probe in probes() {
            for (index, input) in probe.inputs.enumerated() {
                lines.append("\(probe.name) \(input) => \(probe.run(index))")
            }
        }
        return lines
    }

    private func withTimeZone<T>(_ identifier: String, _ body: () -> T) -> T {
        let previous = NSTimeZone.default
        setenv("TZ", identifier, 1)
        (NSTimeZone.default, _) = (TimeZone(identifier: identifier)!, tzset())
        defer { (NSTimeZone.default, _, _) = (previous, unsetenv("TZ"), tzset()) }
        return body()
    }

    private func recorded() throws -> [String] {
        try String(contentsOf: FormattingGoldenTests.fixture, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
    }

    private func compare(_ lines: [String], with expected: [String]) {
        XCTAssertEqual(lines.count, expected.count)
        for (line, recorded) in zip(lines, expected) where line != recorded {
            XCTFail("\(line)\n   recorded: \(recorded)")
        }
    }

    func testTextsWithoutRegionOrTimeZoneMatchTheRecordedOutput() throws {
        let names = ["autoremoveLocalized", "stringForDuration", "stringForTime", "stringForTimestamp", "timeIntervalString", "timerText"]
        func fixed(_ lines: [String]) -> [String] {
            lines.filter { line in names.contains { line.hasPrefix("UTC \($0) ") } }
        }
        let lines = fixed(render().map { "UTC \($0)" })
        XCTAssertEqual(Set(lines.map { $0.split(separator: " ")[1] }).count, names.count)
        compare(lines, with: fixed(try recorded()))
    }

    #if os(macOS)
    func testFormattingMatchesTheRecordedOutput() throws {
        let lines = ["UTC", "Asia/Dubai", "America/Los_Angeles"].flatMap { zone in
            withTimeZone(zone) { render().map { "\(zone) \($0)" } }
        }
        if ProcessInfo.processInfo.environment["GOLDEN_RECORD"] == "1" {
            try lines.joined(separator: "\n").appending("\n").write(to: FormattingGoldenTests.fixture, atomically: true, encoding: .utf8)
            return
        }
        compare(lines, with: try recorded())
    }
    #endif

    func testFormattingTimings() throws {
        var report: [String] = []
        for probe in probes() {
            var best = Double.infinity
            for _ in 0 ..< 5 {
                let start = ProcessInfo.processInfo.systemUptime
                for _ in 0 ..< 20 {
                    for index in probe.inputs.indices {
                        _ = probe.run(index)
                    }
                }
                best = min(best, ProcessInfo.processInfo.systemUptime - start)
            }
            report.append(String(format: "%@ %.3f", probe.name, best * 1000))
        }
        if let path = ProcessInfo.processInfo.environment["GOLDEN_TIMINGS"] {
            try report.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}

private enum DateTimeEntityFormatGolden {
    static var formats: [MessageTextEntityType.DateTimeFormat] {
        return [
            .full(timeFormat: .short, dateFormat: nil, dayOfWeek: false),
            .full(timeFormat: .long, dateFormat: nil, dayOfWeek: false),
            .full(timeFormat: nil, dateFormat: .short, dayOfWeek: false),
            .full(timeFormat: nil, dateFormat: .long, dayOfWeek: true),
            .full(timeFormat: .short, dateFormat: .long, dayOfWeek: true),
            .full(timeFormat: .long, dateFormat: .short, dayOfWeek: false)
        ]
    }
}
