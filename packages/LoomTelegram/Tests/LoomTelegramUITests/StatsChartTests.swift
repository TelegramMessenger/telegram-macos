import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class StatsChartTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ charts: [Value]) throws -> LoomView {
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
        let frame = NSRect(x: 0, y: 0, width: 600, height: 1200)
        let view = LoomView(document: doc, initialState: ["charts": .list(charts)], frame: frame)
        view.media = { _, _ in
            XCTFail("A statistics chart requested a native control")
            return nil
        }
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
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
        let plot = try XCTUnwrap(view.element(id: "growth#1"))
        let card = try XCTUnwrap(view.element(id: "growth"))
        XCTAssertTrue(plot.renderObject is ChartLayer)
        XCTAssertEqual(view.rect(of: plot).size, CGSize(width: 532, height: 250))
        XCTAssertEqual(view.rect(of: card).height, 362)
        XCTAssertEqual(view.rect(of: plot).minX - view.rect(of: card).minX, 34)
    }

    func testSkeletonHandoffKeepsTheNextChartInPlace() throws {
        let view = try makeView([chart("growth", state: "skeleton"), chart("hours")])
        let next = try XCTUnwrap(view.element(id: "hours#1"))
        let frame = view.rect(of: next)
        let skeleton = try XCTUnwrap(view.element(id: "growth#1"))
        XCTAssertEqual(skeleton.frame.height, 338)

        view.runtime.set("charts", .list([chart("growth", revision: 2), chart("hours")]))
        view.updateNow()
        XCTAssertTrue(view.element(id: "growth#2")?.renderObject is ChartLayer)
        XCTAssertTrue(view.element(id: "hours#1") === next)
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
        let plot = try XCTUnwrap(view.element(id: "revenue#1"))
        let options = ChartOptions.parse(plot.style.chartOptions)
        XCTAssertEqual(plot.style.chartType, "stackedBars")
        XCTAssertEqual(options.currency, "TON")
        XCTAssertEqual(options.rate, 5.25)
        XCTAssertEqual(options.xFormat, .day)
        XCTAssertFalse(options.dualAxis)
        XCTAssertFalse(options.zoomToPie)
        XCTAssertEqual(options.minRange, 0.05)
    }
}
