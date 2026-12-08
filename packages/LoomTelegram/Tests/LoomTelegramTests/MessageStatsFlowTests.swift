// Legacy behaviour (MessageStatsController), each asserted below or in the library as noted:
// 1. Title Stats.MessageTitle for a message, Stats.MessageStatsStoryTitle for a story; analytics chat.message_stats or stories.stats with the captured origin (host title and meta, library).
// 2. Until the stats and the public forwards have loaded once: the overview skeleton (3 tiles) and the interactions and reactions chart skeletons (loading).
// 3. Overview: Views tile; Public shares tile only when the forwards count is above 0; private shares as "≈N", titled Stats.MessagePrivateForwardsTitle for a story and Channel.Stats.Overview.Story.PrivateShares for a message (loading; overview and forwards header; forwards).
// 4. Interactions chart (type by interactionsGraphDelta: hourly, 5 min or plain two-axis step) and reactions chart (bars), each under its header, drawn natively through StatsChart; a Failed graph or a chart that fails to parse shows its error, an Empty graph is omitted (charts follow the library).
// 5. An OnDemand graph shows its skeleton and is requested once with loadDetailedGraph (x = delta * 1000 for interactions, delta for reactions); the library shows the loaded graph (legacy kept the placeholder: not copied) and an error after 30 s without a reply.
// 6. Public forwards header and one row per forwarded message or story when the list is not empty (overview and forwards header; forwards).
// 7. Tapping a forward opens the exact message (openMessageObserved) or story (showStoryObserved) with a restricted analytics context and stores its peers; ids no longer in the list do nothing (forwards).
// 8. The stats and forwards contexts live as long as the screen: the source stops when the screen closes (forwards).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class MessageStatsFlowTests: XCTestCase {
    private final class Scenario {
        private final class Stub {
            var publish: ((Value) -> Void)?
            var opened: [Value] = []
            var stopped = false
        }

        private let stub = Stub()
        var opened: [Value] { stub.opened }
        var stopped: Bool { stub.stopped }
        let runtime: LoomRuntime

        init(isStory: Bool = false, environment: LoomEnvironment? = nil) throws {
            let libraries = LoomTelegramLibraries.registry()
            let stub = self.stub
            libraries.implementSource("messageStats.data") { [weak stub] args, _, update in
                XCTAssertTrue(args.isEmpty)
                stub?.publish = update
                return { [weak stub] in
                    stub?.publish = nil
                    stub?.stopped = true
                }
            }
            libraries.implementAction("messageStats.openForward") { [weak stub] args, _ in
                stub?.opened.append(contentsOf: args)
            }
            var source = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { source.deleteLastPathComponent() }
            source.appendPathComponent("StatisticsUI/Sources/StatisticsUI/Loom/statistics.message.loom")
            let document = try LoomCompiler.compile(String(contentsOf: source, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: environment, initialState: ["isStory": .bool(isStory)], lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func show(_ value: Value) throws {
            try XCTUnwrap(stub.publish)(value)
            _ = runtime.flush()
        }

        func row(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(row(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            _ = runtime.flush()
        }

        func texts(in element: Element? = nil) -> [String] {
            guard let root = element ?? runtime.root else { return [] }
            var result: [String] = []
            func visit(_ element: Element) {
                if element.kind == .text { result.append(element.style.text) }
                element.children.forEach(visit)
            }
            visit(root)
            return result
        }
    }

    private func data(shares: Int = 0, charts: [Value] = [], forwards: [Value] = []) -> Value {
        .record(["ready": .bool(true), "views": .int(2048), "publicShares": .int(shares), "privateShares": .int(12), "charts": .list(charts), "forwards": .list(forwards)])
    }

    private func loading() -> Value {
        .record(["ready": .bool(false), "forwards": .list([]), "charts": .list([
            chart("interactions", "Stats.MessageInteractionsTitle", "skeleton"),
            chart("reactions", "Stats.MessageReactionsTitle", "skeleton"),
        ])])
    }

    private func chart(_ id: String, _ titleKey: String, _ state: String, version: Int = 1) -> Value {
        .record(["id": .string(id), "titleKey": .string(titleKey), "chart": .record(["id": .string(id), "state": .string(state), "source": .string("chart:\(id)#\(version)")])])
    }

    private func findChart(_ screen: Scenario, _ id: String) -> Element? {
        var found: Element?
        screen.runtime.root.forEachDescendant { if $0.kind == .chart && $0.style.id == id { found = $0 } }
        return found
    }

    private func media(_ screen: Scenario, _ source: String) -> Element? {
        func find(_ element: Element) -> Element? {
            if element.style.image == source { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(screen.runtime.root)
    }

    private func forward(_ id: String, kind: String, reactions: Int = 0, shares: Int = 0) -> Value {
        .record([
            "id": .string(id), "title": .string("Public channel"), "date": .string("Nov 21, 2026"),
            "avatar": .string("peer:42"), "kind": .string(kind), "live": .bool(false),
            "views": .int(78), "shares": .int(shares), "reactions": .int(reactions),
        ])
    }

    func testLoadingResolvesToOverviewWithNoChartsOrForwards() throws {
        let screen = try Scenario()
        XCTAssertNotNil(screen.row("overviewLoading-0"))
        XCTAssertNotNil(screen.row("overviewLoading-2"))
        XCTAssertNil(screen.row("views"))

        try screen.show(loading())
        XCTAssertNotNil(screen.row("overviewLoading-1"))
        XCTAssertNotNil(findChart(screen, "chart:interactions#1"))
        XCTAssertNotNil(findChart(screen, "chart:reactions#1"))
        XCTAssertTrue(screen.texts().contains("Stats.MessageInteractionsTitle"))
        XCTAssertTrue(screen.texts().contains("Stats.MessageReactionsTitle"))
        screen.runtime.handle("open", [.string("message:12:0:7")])
        _ = screen.runtime.flush()

        let loaded = data()
        try screen.show(loaded)
        XCTAssertNil(screen.row("overviewLoading-0"))
        XCTAssertNil(screen.row("interactions"))
        XCTAssertNil(screen.row("reactions"))
        XCTAssertNil(screen.row("publicShares"))
        XCTAssertFalse(screen.texts().contains("Stats.MessageInteractionsTitle"))
        XCTAssertNotNil(screen.row("views"))
        XCTAssertTrue(screen.texts(in: try XCTUnwrap(screen.row("views"))).contains("Channel.Stats.Overview.Views"))
        let privateShares = try XCTUnwrap(screen.row("privateShares"))
        XCTAssertTrue(screen.texts(in: privateShares).contains("≈12"))
        XCTAssertTrue(screen.texts(in: privateShares).contains("Channel.Stats.Overview.Story.PrivateShares"))
        XCTAssertEqual(screen.runtime.value(of: "data"), loaded)
        XCTAssertTrue(screen.opened.isEmpty)
    }

    func testForwardsOpenExactMessageAndStoryAndIgnoreStaleIDs() throws {
        let screen = try Scenario(isStory: true, environment: EnglishFlowEnvironment())
        let message = "message:12:0:7"
        let story = "story:23:7"
        let otherStory = "story:24:7"
        let loaded = data(shares: 5, forwards: [
            forward(message, kind: "message", reactions: 4),
            forward(story, kind: "story", reactions: 6, shares: 2),
            forward(otherStory, kind: "story"),
        ])
        try screen.show(loaded)
        XCTAssertNotNil(screen.row("publicShares"))
        let privateShares = try XCTUnwrap(screen.row("privateShares"))
        XCTAssertTrue(screen.texts(in: privateShares).contains("Private Shares"))
        let storyRow = try XCTUnwrap(screen.row(story))
        XCTAssertTrue(screen.texts(in: storyRow).contains("78 views"))
        XCTAssertEqual(storyRow.style.accessibilityValue, .string("Nov 21, 2026, 78 views, 2, 6"))
        try screen.tap(message)
        try screen.tap(story)
        try screen.tap(otherStory)
        XCTAssertEqual(screen.opened, [.string(message), .string(story), .string(otherStory)])
        XCTAssertEqual(screen.runtime.value(of: "data"), loaded)

        let empty = data()
        try screen.show(empty)
        XCTAssertNil(screen.row(story))
        screen.runtime.handle("open", [.string(story)])
        _ = screen.runtime.flush()
        XCTAssertEqual(screen.opened.count, 3)
        XCTAssertEqual(screen.runtime.value(of: "data"), empty)
        screen.runtime.stopSources()
        XCTAssertTrue(screen.stopped)
    }

    func testChartsFollowTheLibraryRecords() throws {
        let screen = try Scenario()
        try screen.show(data(charts: [chart("interactions", "Stats.MessageInteractionsTitle", "skeleton"), chart("reactions", "Stats.MessageReactionsTitle", "skeleton")]))
        XCTAssertNotNil(screen.row("interactions"))
        XCTAssertNotNil(findChart(screen, "chart:interactions#1"))
        XCTAssertNotNil(findChart(screen, "chart:reactions#1"))

        try screen.show(data(charts: [chart("interactions", "Stats.MessageInteractionsTitle", "chart", version: 2), chart("reactions", "Stats.MessageReactionsTitle", "error", version: 2)]))
        XCTAssertNil(findChart(screen, "chart:interactions#1"))
        XCTAssertNotNil(findChart(screen, "chart:interactions#2"))
        XCTAssertNotNil(findChart(screen, "chart:reactions#2"))
        XCTAssertNotNil(screen.row("reactions"))

        try screen.show(data(charts: [chart("reactions", "Stats.MessageReactionsTitle", "unavailable", version: 3)]))
        let unavailable = try XCTUnwrap(findChart(screen, "chart:reactions#3"))
        XCTAssertEqual(ChartOptions.parse(unavailable.style.chartOptions).error, "UnknownError")

        try screen.show(data(charts: [chart("reactions", "Stats.MessageReactionsTitle", "chart", version: 3)]))
        XCTAssertNil(screen.row("interactions"))
        XCTAssertFalse(screen.texts().contains("Stats.MessageInteractionsTitle"))
        XCTAssertTrue(screen.texts().contains("Stats.MessageReactionsTitle"))
        XCTAssertTrue(screen.opened.isEmpty)
    }

    func testOverviewSharesTileAndForwardsHeaderFollowTheData() throws {
        let screen = try Scenario()
        try screen.show(data(shares: 5))
        let publicShares = try XCTUnwrap(screen.row("publicShares"))
        XCTAssertTrue(screen.texts(in: publicShares).contains("Stats.MessagePublicForwardsTitle"))
        XCTAssertTrue(screen.texts(in: publicShares).contains("5"))
        XCTAssertFalse(screen.texts().contains("Stats.MessagePublicForwardsTitle.Header"))

        let message = "message:12:0:7"
        try screen.show(data(shares: 5, forwards: [forward(message, kind: "message")]))
        XCTAssertTrue(screen.texts().contains("Stats.MessagePublicForwardsTitle.Header"))
        XCTAssertNotNil(screen.row(message))
        XCTAssertTrue(screen.opened.isEmpty)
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
        let screen = try Scenario()
        try screen.show(data())
        LayoutEngine(measurer: FixedMeasurer()).layout(screen.runtime.root, in: CGSize(width: 1000, height: 500))
        let first = try XCTUnwrap(screen.row("views"))
        XCTAssertEqual(absoluteMinX(first), 200)
    }
}
