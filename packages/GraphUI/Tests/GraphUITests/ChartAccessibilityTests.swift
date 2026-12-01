import Cocoa
import XCTest
import Accessibility
import TGUIKit
import GraphCore
@testable import GraphUI

final class ChartAccessibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Telegram-Mac/en.lproj/Localizable.strings").standardizedFileURL
        let table = NSDictionary(contentsOf: url) as? [String: String] ?? [:]
        uiLocalizationFunc = { table[$0] ?? $0 }
    }

    private func collection(axis: [Double], series: [(String, [Double])]) throws -> ChartsCollection {
        var columns: [[Any]] = [["x"] + axis.map { Int($0) }]
        var types: [String: String] = ["x": "x"]
        var names: [String: String] = [:]
        var colors: [String: String] = [:]
        for (index, item) in series.enumerated() {
            let id = "y\(index)"
            columns.append([id] + item.1.map { Int($0) })
            types[id] = "line"
            names[id] = item.0
            colors[id] = "#3497ED"
        }
        return try ChartsCollection(from: ["columns": columns, "types": types, "names": names, "colors": colors])
    }

    private let day: Double = 24 * 60 * 60 * 1000
    private let start: Double = 1_785_888_000_000

    func testSummaryNamesEachVisibleSeriesWithItsPeakAndLowest() throws {
        let data = ChartAccessibilityData(collection: try collection(axis: [start, start + day, start + 2 * day], series: [("Views", [10, 1200, 3]), ("Shares", [1, 2, 0])]), visibility: [true, true], range: 0 ... 1, title: "Period title")
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateStyle = .medium
        let peakDay = formatter.string(from: Date(timeIntervalSince1970: (start + day) / 1000))
        XCTAssertEqual(data.summary, "Period title. Views, highest 1,200 on \(peakDay), lowest 3. Shares, highest 2 on \(peakDay), lowest 0")
        XCTAssertEqual(data.period, "Period title")
    }

    func testHiddenSeriesAndRangeAreLeftOut() throws {
        let axis = (0 ..< 11).map { start + Double($0) * day }
        let data = ChartAccessibilityData(collection: try collection(axis: axis, series: [("Views", (0 ..< 11).map(Double.init)), ("Shares", Array(repeating: 5, count: 11))]), visibility: [true, false], range: 0.5 ... 1, title: "")
        XCTAssertEqual(data.series.map(\.name), ["Views"])
        XCTAssertEqual(data.series[0].values, [5, 6, 7, 8, 9, 10])
        XCTAssertEqual(data.dates.first, Date(timeIntervalSince1970: axis[5] / 1000))
        XCTAssertTrue(data.period.contains(" – "))
    }

    func testHourOfDayAxisReadsAsTimes() throws {
        let data = ChartAccessibilityData(collection: try collection(axis: (0 ..< 24).map(Double.init), series: [("Views", (0 ..< 24).map { $0 == 14 ? 900 : 10 })]), visibility: [true], range: 0 ... 1, title: "")
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let time: (Double) -> String = { formatter.string(from: Date(timeIntervalSince1970: $0 * 60 * 60)) }
        XCTAssertEqual(data.period, "\(time(0)) – \(time(23))")
        XCTAssertEqual(data.summary, "\(time(0)) – \(time(23)). Views, highest 900 at \(time(14)), lowest 10")
    }

    func testEmptyChartSaysNoData() {
        let data = ChartAccessibilityData(title: "", dates: [], series: [])
        XCTAssertEqual(data.summary, "No data")
        XCTAssertEqual(data.period, "")
    }

    @available(macOS 12.0, *)
    func testAudioGraphDescriptorCarriesEveryPoint() throws {
        let data = ChartAccessibilityData(collection: try collection(axis: [start, start + day], series: [("Views", [4, 8])]), visibility: [true], range: 0 ... 1, title: "T")
        let descriptor = data.descriptor
        XCTAssertEqual(descriptor.title, "T")
        XCTAssertEqual(descriptor.series.count, 1)
        XCTAssertEqual(descriptor.series[0].dataPoints.count, 2)
        XCTAssertEqual((descriptor.yAxis as? AXNumericDataAxisDescriptor)?.range, 4 ... 8)
    }
}
