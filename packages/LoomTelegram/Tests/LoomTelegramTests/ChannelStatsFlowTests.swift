import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-069), ChannelStatsViewController.swift before this commit:
// 1. Title ChannelStats.Title, analytics screen peer_info.stats (testMeta).
// 2. While the stats load: the overview skeleton and the growth, followers and notifications chart skeletons (statisticsSkeletonEntries) (testGlassLoadingThenChartsInOrder).
// 3. Overview: ChannelOverviewStatsRowItem with followers, enabled notifications and the per-post and per-story views, shares and reactions that are above zero [items: swift ChannelStatsLoomLibrary.overview] (testGlassLoadingThenChartsInOrder).
// 4. Charts in order: growth, followers, notifications, views by hours always; views by source, new followers by source, languages, interactions, reactions, story interactions and story reactions only when not empty; an Empty graph draws nothing [order and filter: swift ChannelStatsLoomLibrary.graphs] (testGlassLoadingThenChartsInOrder).
// 5. A chart is a StatisticRowItem when loaded (zoom loads the detailed graph through loadDetailedGraph), a placeholder while on demand, the error text when failed; each on-demand graph is requested once per token [swift: StatisticsLoomCharts.update, the requested map] (testChartStatesSwapInPlace).
// 6. Top recent posts: messages and stories with interactions, newest first, only once the stats are loaded; tapping one pushes MessageStatsController for the message or story [subject and analytics origin: swift openPost] (testRecentMessageAndStoryOpenByStableId).
// 7. Leaving the screen stops the stats, story list and message subscriptions (testRecentMessageAndStoryOpenByStableId).

final class ChannelStatsFlowTests: XCTestCase {
    private final class Session {
        let runtime: LoomRuntime
        let document: Document
        var publish: (Value) -> Void = { _ in }
        var opened: [String] = []
        var detailRequest: (args: [Value], call: LoomCall)?
        var sourceStopped = false

        init(environment: LoomEnvironment? = nil) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let path = root.appendingPathComponent("StatisticsUI/Sources/StatisticsUI/Loom/channel.statistics.loom")
            let source = try String(contentsOf: path, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: { name, _ in
                let module = path.deletingLastPathComponent().appendingPathComponent(name)
                return try LoomModuleSource(id: module.path, text: String(contentsOf: module, encoding: .utf8))
            }).encoded())
            runtime = LoomRuntime(document: document, environment: environment, trust: .app)
            libraries.implementSource("channelStatistics.state") { [weak self] _, _, update in
                self?.publish = update
                return { [weak self] in self?.sourceStopped = true }
            }
            libraries.implementAction("channelStatistics.openPost") { [weak self] args, _ in
                if let id = args.first?.asString { self?.opened.append(id) }
            }
            libraries.implementAction("channelStatistics.loadChartDetail") { [weak self] args, call in
                self?.detailRequest = (args, call)
            }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.flush()
        }

        func elements() -> [Element] {
            var items: [Element] = []
            func visit(_ element: Element) {
                items.append(element)
                element.children.forEach(visit)
            }
            visit(runtime.root)
            return items
        }

        func tiles() -> [Element] {
            elements().filter { $0.style.id.hasPrefix("overviewTile") }
        }

        func media(_ name: String) -> Bool {
            elements().contains { $0.kind == .media && $0.style.image == name }
        }

        func charts() -> [String] {
            elements().filter { $0.kind == .chart }.map(\.style.id)
        }

        func update(_ data: Value) {
            publish(data)
            _ = runtime.flush()
        }
    }

    private func chart(_ id: String, _ state: String, _ version: Int) -> Value {
        .record(["id": .string(id), "titleKey": .string("ChannelStats.Graph." + id), "chart": .record(["id": .string(id), "state": .string(state), "source": .string("chart:\(id)#\(version)")])])
    }

    private func state(loading: Bool = false, graphs: [Value] = [], posts: [Value] = [], firstMetric: (value: String, detail: String)? = nil) -> Value {
        let tiles: [Value] = (0..<3).map { index in
            let metric = index == 0 ? firstMetric : nil
            return .record(["id": .int(index), "title": .string("Title\(index)"), "value": .string(metric?.value ?? "\(index + 1)"), "detail": .string(metric?.detail ?? ""), "tint": .string(metric == nil ? "" : "green")])
        }
        let rows: [Value] = [
            .record(["id": 0, "tiles": .list(Array(tiles.prefix(2)))]),
            .record(["id": 2, "tiles": .list(Array(tiles.suffix(1)))]),
        ]
        return .record([
            "ready": true, "loading": .bool(loading),
            "overview": .record([
                "id": "overview", "state": .string(loading ? "skeleton" : "overview"), "rows": .list(rows),
            ]),
            "graphs": .list(graphs), "posts": .list(posts),
        ])
    }

    private func post(_ id: String, title: String, story: Bool) -> Value {
        .record([
            "id": .string(id), "title": .string(title), "date": "Nov 20, 2026",
            "views": 1234, "shares": "10", "likes": "8",
            "image": .string(story ? "media:" + id : ""), "story": .bool(story), "live": false
        ])
    }

    func testOverviewTilesAt600Points() throws {
        let session = try Session()
        session.update(state())
        LayoutEngine(measurer: FixedMeasurer()).layout(session.runtime.root, in: CGSize(width: 600, height: 500))
        let tiles = session.tiles()
        let frames = tiles.map { tile in
            var frame = tile.frame
            var parent = tile.layoutParent
            while let ancestor = parent {
                frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
                parent = ancestor.layoutParent
            }
            return frame
        }
        XCTAssertEqual(frames.map(\.width), [276, 276, 276])
        XCTAssertEqual(frames.map(\.minX), [20, 304, 20])
        XCTAssertEqual(frames.map(\.height), [60, 60, 60])
        if frames.count == 3 {
            XCTAssertEqual(frames[2].minY - frames[0].minY, 68)
        }
    }

    func testNarrowOverviewMovesDetailBelowTheFullValue() throws {
        let session = try Session()
        let value = "120,142"
        let detail = "+4,321 (3.7%)"
        session.update(state(firstMetric: (value, detail)))
        let metric = try XCTUnwrap(session.elements().first { $0.style.text == value })
        let delta = try XCTUnwrap(session.elements().first { $0.style.text == detail })
        let pill = try XCTUnwrap(delta.layoutParent?.layoutParent)
        let layout = LayoutEngine(measurer: FixedMeasurer())
        layout.layout(session.runtime.root, in: CGSize(width: 600, height: 500))
        let fullWidth = metric.frame.width
        XCTAssertEqual(pill.frame.minY, metric.frame.minY)

        layout.layout(session.runtime.root, in: CGSize(width: 310, height: 500))
        XCTAssertEqual(metric.frame.width, fullWidth)
        XCTAssertGreaterThanOrEqual(pill.frame.minY, metric.frame.maxY)
    }

    private func overviewState(skeleton: Bool, metrics: [(title: String, value: String)]) -> Value {
        let tiles: [Value] = metrics.enumerated().map { index, metric in
            .record(["id": .int(index), "title": .string(metric.title), "value": .string(metric.value), "spokenValue": .string(metric.value), "detail": .string(""), "tint": .string("")])
        }
        let rows: [Value] = stride(from: 0, to: tiles.count, by: 2).map { start in
            .record(["id": .int(start), "tiles": .list(Array(tiles[start..<min(start + 2, tiles.count)]))])
        }
        return .record([
            "ready": true, "loading": .bool(skeleton),
            "overview": .record(["id": "overview", "state": .string(skeleton ? "skeleton" : "overview"), "rows": .list(rows)]),
            "graphs": .list([]), "posts": .list([]),
        ])
    }

    func testOverviewTextsKeepFullWidthAfterSkeleton() throws {
        let session = try Session()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        let size = CGSize(width: 600, height: 500)
        session.update(overviewState(skeleton: true, metrics: Array(repeating: (title: "0", value: "0"), count: 4)))
        layout.layout(session.runtime.root, in: size)
        let metrics = [(title: "Followers", value: "120,142"), (title: "Notifications", value: "3.2K"), (title: "Shares", value: "300"), (title: "Views", value: "9,876")]
        session.update(overviewState(skeleton: false, metrics: metrics))
        layout.layout(session.runtime.root, in: size)
        for metric in metrics {
            for text in [metric.title, metric.value] {
                let element = try XCTUnwrap(session.elements().first { $0.kind == .text && $0.style.text == text })
                XCTAssertEqual(element.frame.width, CGFloat(text.count * 7), "\(text)")
            }
        }
    }

    func testMeta() throws {
        let session = try Session()
        XCTAssertEqual(session.document.meta["analytics"], .string("peer_info.stats"))
        XCTAssertEqual(session.document.title, "ChannelStats.Title")
    }

    func testGlassLoadingThenChartsInOrder() throws {
        let session = try Session()
        session.update(state(loading: true, graphs: [chart("growthGraph", "skeleton", 1), chart("followersGraph", "skeleton", 1), chart("muteGraph", "skeleton", 1)]))
        XCTAssertEqual(session.tiles().count, 3)
        XCTAssertEqual(session.charts(), ["chart:growthGraph#1", "chart:followersGraph#1", "chart:muteGraph#1"])
        XCTAssertFalse(session.elements().contains { $0.style.text == "ChannelStats.Recent.Header" })

        let ids = ["growthGraph", "followersGraph", "muteGraph", "topHoursGraph", "languagesGraph"]
        session.update(state(graphs: ids.map { chart($0, "chart", 2) }))
        XCTAssertEqual(session.tiles().count, 3)
        XCTAssertTrue(session.elements().contains { $0.style.text == "Title0" })
        XCTAssertTrue(session.elements().contains { $0.style.text == "3" })
        XCTAssertEqual(session.charts(), ids.map { "chart:\($0)#2" })
        XCTAssertEqual(session.elements().filter { $0.style.text.hasPrefix("ChannelStats.Graph.") }.map(\.style.text), ids.map { "ChannelStats.Graph." + $0 })
        XCTAssertTrue(session.elements().contains { $0.style.text == "ChannelStats.Overview" })
    }

    func testChartStatesSwapInPlace() throws {
        let session = try Session()
        for (state, version) in [("skeleton", 1), ("chart", 2), ("error", 3)] {
            session.update(self.state(graphs: [chart("growthGraph", state, version)]))
            XCTAssertEqual(session.charts(), ["chart:growthGraph#\(version)"])
        }
    }

    func testZoomRequestsDetailAndRejectsAReplyForAnOlderChart() throws {
        let session = try Session()
        let id = "growthGraph"
        let x = 1_700_000_000.0
        session.update(state(graphs: [chart(id, "chart", 1)]))
        let plot = try XCTUnwrap(session.elements().first { $0.kind == .chart })
        session.runtime.performChartZoom(plot, x: x, index: 0)
        let request = try XCTUnwrap(session.detailRequest)
        XCTAssertEqual(request.args, ["chart:growthGraph#1", .double(x)])

        let detail: Value = ["type": "step", "x": [.double(x), .double(x + 3600)], "options": ["zoomed": true]]
        request.call.send("statsChartDetail", ["growthGraph", "chart:growthGraph#1", detail])
        RunLoop.main.run(until: Date())
        _ = session.runtime.flush()
        XCTAssertTrue(ChartOptions.parse(plot.style.chartOptions).zoomed)

        session.runtime.performChartZoomOut(plot)
        _ = session.runtime.flush()
        XCTAssertFalse(ChartOptions.parse(plot.style.chartOptions).zoomed)

        session.update(state(graphs: [chart(id, "chart", 2)]))
        request.call.send("statsChartDetail", ["growthGraph", "chart:growthGraph#1", detail])
        RunLoop.main.run(until: Date())
        _ = session.runtime.flush()
        let current = try XCTUnwrap(session.elements().first { $0.kind == .chart })
        XCTAssertFalse(ChartOptions.parse(current.style.chartOptions).zoomed)
        XCTAssertEqual(current.style.id, "chart:growthGraph#2")
    }

    func testRecentMessageAndStoryOpenByStableId() throws {
        let session = try Session(environment: EnglishFlowEnvironment())
        let story = "story.42.7"
        let message = "message.42_0_7"
        session.update(state(posts: [post(story, title: "", story: true), post(message, title: "News update", story: false)]))
        XCTAssertTrue(session.elements().contains { $0.style.text == "TOP RECENT POSTS" })
        XCTAssertEqual(session.elements().map(\.style.id).filter { $0 == story || $0 == message }, [story, message])
        let storyRow = try XCTUnwrap(session.elements().first { $0.style.id == story })
        XCTAssertEqual(storyRow.style.accessibilityLabel, "Story")
        XCTAssertEqual(storyRow.style.accessibilityValue, .string("Nov 20, 2026, 1,234 views, 10, 8"))
        for id in [message, story] {
            let row = try XCTUnwrap(session.elements().first { $0.style.id == id })
            session.runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = session.runtime.flush()
        }
        XCTAssertEqual(session.opened, [message, story])

        session.update(state())
        XCTAssertFalse(session.elements().contains { $0.style.id == story || $0.style.id == message })
        XCTAssertFalse(session.elements().contains { $0.style.text == "TOP RECENT POSTS" })
        session.runtime.stopSources()
        XCTAssertTrue(session.sourceStopped)
    }

    private func absoluteMinX(_ element: Element) -> CGFloat {
        var x = element.frame.minX
        var parent = element.layoutParent
        while let ancestor = parent {
            x += ancestor.frame.minX
            parent = ancestor.layoutParent
        }
        return x
    }

    func testOverviewIsCenteredInAWideWindow() throws {
        let session = try Session()
        session.update(state())
        LayoutEngine(measurer: FixedMeasurer()).layout(session.runtime.root, in: CGSize(width: 1000, height: 500))
        let first = try XCTUnwrap(session.tiles().first)
        XCTAssertEqual(absoluteMinX(first), 200)
    }
}
