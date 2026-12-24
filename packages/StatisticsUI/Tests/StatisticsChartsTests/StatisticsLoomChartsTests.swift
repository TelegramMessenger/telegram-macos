import LoomCore
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StatisticsCharts

final class StatisticsLoomChartsTests: XCTestCase {
    private let json = #"{"columns":[["x",1700000000000,1700086400000],["y0",10,20]],"types":{"x":"x","y0":"line"},"names":{"y0":"Views"},"colors":{"y0":"BLUE#007AFF"}}"#

    private func fields(_ value: Value) -> LoomRecord {
        guard case let .record(record) = value else { return LoomRecord() }
        return record
    }

    func testALoadedGraphBecomesAChartThatKeepsItsSource() {
        let charts = StatisticsLoomCharts()
        let first = charts.update("views", graph: .Loaded(token: nil, data: json), type: .lines)
        let record = fields(first)
        XCTAssertEqual(record["state"], "chart")
        XCTAssertEqual(record["kind"], "lines")
        XCTAssertEqual(record["x"], .list([.double(1_700_000_000), .double(1_700_086_400)]))
        XCTAssertEqual(record["zoomable"], false)
        XCTAssertEqual(charts.update("views", graph: .Loaded(token: nil, data: json), type: .lines), first)
        XCTAssertNotEqual(fields(charts.update("views", graph: .Loaded(token: nil, data: json), type: .bars))["source"], record["source"])
    }

    func testOnlyStepChartsZoomIntoDetails() {
        let charts = StatisticsLoomCharts()
        for (type, isZoomable) in [(ChartItemType.step, true), (.twoAxisStep, true), (.lines, false), (.currency("TON"), false)] {
            let chart = fields(charts.update("a", graph: .Loaded(token: "t", data: json), type: type, loadDetails: { _, _ in .single(nil) }))
            XCTAssertEqual(chart["zoomable"], .bool(isZoomable))
        }
        XCTAssertEqual(fields(charts.update("a", graph: .Loaded(token: "t", data: json), type: .step))["zoomable"], false)
        XCTAssertEqual(fields(charts.update("b", graph: .Loaded(token: nil, data: json), type: .currency("TON"), rate: 2))["currency"], "TON")
    }

    func testGraphsWithoutDataSayWhy() {
        let charts = StatisticsLoomCharts()
        XCTAssertEqual(fields(charts.update("a", graph: .OnDemand(token: "t"), type: .lines, seriesCount: 3))["seriesCount"], 3)
        XCTAssertEqual(fields(charts.update("a", graph: .Failed(error: "Too early"), type: .lines))["error"], "Too early")
        XCTAssertEqual(fields(charts.update("a", graph: .Loaded(token: nil, data: "{"), type: .lines))["state"], "error")
        XCTAssertEqual(fields(charts.update("a", graph: nil, type: .lines))["state"], "unavailable")
        XCTAssertEqual(charts.update("a", graph: .Empty, type: .lines), ["id": "a", "state": "empty"])
    }
}
