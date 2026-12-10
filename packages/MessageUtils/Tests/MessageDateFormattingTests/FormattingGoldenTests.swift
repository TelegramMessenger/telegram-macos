import Foundation
import MessageDateFormatting
import XCTest
import TelegramCore
import FoundationUtils
import AppKit
import TelegramTheme
import TGUIKit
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
        let sizes: [Int64] = [0, 1, 1023, 1024, 1536, 1_048_576, 5_368_709_120]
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
        result.append(Probe(name: "formatDHm", inputs: durations.map { "\($0)" }) { i in formatDHm(from: durations[i]) })
        result.append(Probe(name: "DateSelectorUtil.formatDay", inputs: stamps.map { "\($0)" }) { i in DateSelectorUtil.formatDay(Date(timeIntervalSince1970: TimeInterval(stamps[i]))) })
        result.append(Probe(name: "DateSelectorUtil.formatTime", inputs: stamps.map { "\($0)" }) { i in DateSelectorUtil.formatTime(Date(timeIntervalSince1970: TimeInterval(stamps[i]))) })
        result.append(Probe(name: "DateSelectorUtil.shortFormatTime", inputs: stamps.map { "\($0)" }) { i in DateSelectorUtil.shortFormatTime(Date(timeIntervalSince1970: TimeInterval(stamps[i]))) })
        result.append(Probe(name: "dataSizeString", inputs: sizes.map { "\($0)" }) { i in dataSizeString(sizes[i], formatting: DataSizeStringFormatting.current) })
        result.append(Probe(name: "autoremoveLocalized", inputs: ttls.map { "\($0)" }) { i in autoremoveLocalized(ttls[i]) })
        result.append(Probe(name: "timeIntervalString", inputs: ttls.map { "\($0)" }) { i in timeIntervalString(ttls[i]) })
        result.append(Probe(name: "timerText", inputs: durations.map { "\($0)" }) { i in timerText(Int(durations[i])) })
        result.append(Probe(name: "shortTimeIntervalString", inputs: durations.map { "\($0)" }) { i in shortTimeIntervalString(value: durations[i]) })
        let formats: [MessageTextEntityType.DateTimeFormat] = DateTimeEntityFormatGolden.formats
        result.append(Probe(name: "formatDateTimeEntity", inputs: formats.indices.flatMap { f in stamps.map { "\(f):\($0)" } }) { i in formatDateTimeEntity(format: formats[i / stamps.count], date: stamps[i % stamps.count]) })
        return result
    }

    override class func setUp() {
        super.setUp()
        let pixel: CGImage = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in NSImage(cgImage: pixel, size: NSMakeSize(1, 1)) }, icons: { palette, bubbled in
            return generateIcons(from: palette, bubbled: bubbled)
        }, chatGroupToggleSelected: { _, _ in pixel }, chatGroupToggleUnselected: { _, _ in pixel }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }, liveStreamBadgeColor: { .red }))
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
        NSTimeZone.default = TimeZone(identifier: identifier)!
        defer { NSTimeZone.default = previous }
        return body()
    }

    func testFormattingMatchesTheRecordedOutput() throws {
        let lines = ["UTC", "Asia/Dubai", "America/Los_Angeles"].flatMap { zone in
            withTimeZone(zone) { render().map { "\(zone) \($0)" } }
        }
        if ProcessInfo.processInfo.environment["GOLDEN_RECORD"] == "1" {
            try lines.joined(separator: "\n").appending("\n").write(to: FormattingGoldenTests.fixture, atomically: true, encoding: .utf8)
            return
        }
        let expected = try String(contentsOf: FormattingGoldenTests.fixture, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, expected.count)
        for (line, recorded) in zip(lines, expected) where line != recorded {
            XCTFail("\(line)\n   recorded: \(recorded)")
        }
    }

    func testFormattingTimings() throws {
        var report: [String] = []
        for probe in probes() {
            var best = Double.infinity
            for _ in 0 ..< 5 {
                let start = CFAbsoluteTimeGetCurrent()
                for _ in 0 ..< 20 {
                    for index in probe.inputs.indices {
                        _ = probe.run(index)
                    }
                }
                best = min(best, CFAbsoluteTimeGetCurrent() - start)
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
