import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class StatsChartTests: WindowTestCase {
    private func makeView(_ charts: [Value]) throws -> any LoomPageView {
        let source = """
        state charts = []
        Screen {
            for chart in charts key chart.id {
                SectionGap()
                Header(text: chart.id)
                StatsChart(chart: chart).id(chart.id)
            }
            SectionGap()
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let frame = CGRect(x: 0, y: 0, width: 600, height: 1200)
        let view = LoomPlatformView.openPage(document: doc, initialState: ["charts": .list(charts)], frame: frame)
        view.media = { _, _ in
            XCTFail("A statistics chart requested a native control")
            return nil
        }
        return mountTestView(view, windows: &windows)
    }

    private func chart(_ id: String, state: String = "chart", revision: Int = 1) -> Value {
        [
            "id": .string(id), "state": .string(state), "source": .string("\(id)#\(revision)"), "seriesCount": 2,
            "type": "line", "x": [0, 1, 2], "range": [0, 1],
            "series": [
                ["id": "y0", "name": "Joined", "color": "#3497ED", "values": [1, 4, 3]],
                ["id": "y1", "name": "Left", "color": "#F34C44", "values": [2, 1, 3]],
            ],
        ]
    }

    func testChartUsesLayerRenderingAndLegacyCardInsets() throws {
        let view = try makeView([chart("growth")])
        let plot = try XCTUnwrap(view.element(withId: "growth#1"))
        let card = try XCTUnwrap(view.element(withId: "growth"))
        XCTAssertNotNil(chartLayer(view, "growth#1", .chart))
        XCTAssertEqual(view.rect(of: plot).size, CGSize(width: 532, height: 250))
        XCTAssertEqual(view.rect(of: card).height, 362)
        XCTAssertEqual(view.rect(of: plot).minX - view.rect(of: card).minX, 34)
    }

    func testSkeletonHandoffKeepsTheNextChartInPlace() throws {
        let view = try makeView([chart("growth", state: "skeleton"), chart("hours")])
        let next = try XCTUnwrap(view.element(withId: "hours#1"))
        let frame = view.rect(of: next)
        let skeleton = try XCTUnwrap(view.element(withId: "growth#1"))
        XCTAssertEqual(view.rect(of: skeleton).height, 338)

        view.setAndUpdate("charts", .list([chart("growth", revision: 2), chart("hours")]))
        XCTAssertNotNil(chartLayer(view, "growth#2", .chart))
        XCTAssertTrue(view.element(withId: "hours#1") === next)
        XCTAssertEqual(view.rect(of: next), frame)
    }

    func testStatsChartResolvesRawKindRangeAndOptions() throws {
        let day: Double = 86_400
        let base: Double = 1_700_000_000
        let x: [Value] = (0..<120).map { .double(base + Double($0) * day) }
        let rawChart: Value = [
            "id": "revenue", "state": "chart", "source": "revenue#1", "kind": "currency",
            "x": .list(x), "currency": "TON", "rate": 5.25, "zoomable": false, "zoomed": false,
            "series": [["id": "y0", "name": "Revenue", "color": "#3497ED", "values": .list((0..<120).map { .double(Double($0)) })]],
        ]
        let view = try makeView([rawChart])
        let plot = try XCTUnwrap(view.element(withId: "revenue#1"))
        guard case let .record(options) = plot.style.chartOptions else { return XCTFail() }
        XCTAssertEqual(plot.style.chartType, "stackedBars")
        XCTAssertEqual(options["currency"]?.asString, "TON")
        XCTAssertEqual(options["rate"]?.asDouble, 5.25)
        XCTAssertEqual(options["xFormat"]?.asString, "day")
        XCTAssertEqual(options["dualAxis"], .bool(false))
        XCTAssertEqual(options["zoomToPie"], .bool(false))
        XCTAssertEqual(options["minRange"]?.asDouble, 0.05)
    }
}
