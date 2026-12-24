import LoomCore
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomAppDataChartStoreTests: XCTestCase {
    func testRevenueChartsDoNotOfferADayZoom() {
        let charts = LoomAppDataChartStore { _ in LoomAppDataChartData(x: [1_700_000_000], series: []) }
        func zoomable(_ kind: LoomAppDataChartStore.Kind) -> Value? {
            let record = charts.record(kind.rawValue, .Loaded(token: "token", data: ""), kind: kind, seriesCount: 1, detail: { _, _ in .single(nil) })
            guard case let .record(fields) = record else { return nil }
            return fields["zoomable"]
        }
        XCTAssertEqual(zoomable(.currency), .bool(false))
        XCTAssertEqual(zoomable(.step), .bool(true))
        XCTAssertEqual(zoomable(.twoAxisStep), .bool(true))
    }
}
