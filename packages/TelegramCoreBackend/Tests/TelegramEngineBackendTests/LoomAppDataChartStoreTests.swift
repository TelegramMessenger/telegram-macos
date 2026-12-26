import LoomCore
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomAppDataChartStoreTests: XCTestCase {
    private let json = #"{"columns":[["x",1700000000000,1700086400000],["y0",10,20]],"types":{"x":"x","y0":"line"},"names":{"y0":"Views"},"colors":{"y0":"BLUE#007AFF"}}"#
    private let charts = LoomAppDataChartStore()

    private func fields(_ value: Value) -> LoomRecord {
        guard case let .record(record) = value else { return LoomRecord() }
        return record
    }

    func testALoadedGraphBecomesAChartThatKeepsItsSource() {
        let first = charts.record("views", .Loaded(token: nil, data: json), kind: .lines, seriesCount: 2)
        let record = fields(first)
        XCTAssertEqual(record["state"], "chart")
        XCTAssertEqual(record["kind"], "lines")
        XCTAssertEqual(record["x"], .list([.double(1_700_000_000), .double(1_700_086_400)]))
        XCTAssertEqual(record["zoomable"], false)
        XCTAssertEqual(charts.record("views", .Loaded(token: nil, data: json), kind: .lines, seriesCount: 2), first)
        XCTAssertNotEqual(fields(charts.record("views", .Loaded(token: nil, data: json), kind: .bars, seriesCount: 2))["source"], record["source"])
    }

    func testOnlyStepChartsZoomIntoDetails() {
        for (kind, isZoomable) in [(LoomAppDataChartStore.Kind.step, true), (.twoAxisStep, true), (.lines, false), (.currency, false)] {
            let chart = fields(charts.record("a", .Loaded(token: "t", data: json), kind: kind, seriesCount: 1, detail: { _, _ in .single(nil) }))
            XCTAssertEqual(chart["zoomable"], .bool(isZoomable))
        }
        XCTAssertEqual(fields(charts.record("a", .Loaded(token: "t", data: json), kind: .step, seriesCount: 1))["zoomable"], false)
        XCTAssertEqual(fields(charts.record("b", .Loaded(token: nil, data: json), kind: .currency, seriesCount: 1, currency: "TON", rate: 2))["currency"], "TON")
    }

    func testGraphsWithoutDataSayWhy() {
        XCTAssertEqual(fields(charts.record("a", .OnDemand(token: "t"), kind: .lines, seriesCount: 3))["seriesCount"], 3)
        XCTAssertEqual(fields(charts.record("a", .Failed(error: "Too early"), kind: .lines, seriesCount: 2))["error"], "Too early")
        XCTAssertEqual(fields(charts.record("a", .Loaded(token: nil, data: "{"), kind: .lines, seriesCount: 2))["state"], "error")
        XCTAssertEqual(fields(charts.unavailable("a"))["state"], "unavailable")
        XCTAssertEqual(charts.record("a", .Empty, kind: .lines, seriesCount: 2), ["id": "a", "state": "empty"])
    }
}
