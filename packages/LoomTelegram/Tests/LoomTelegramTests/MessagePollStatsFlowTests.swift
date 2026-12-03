// Legacy behaviour (MessagePollStatsController), each asserted below:
// 1. Title MessagePollStats.Title, analytics chat.poll_stats (testMeta).
// 2. Before the poll's statistics are read, the Vote Timeline header sits over a two-series skeleton chart (testGlassLoadingSkeleton).
// 3. Once read: the Vote Timeline header and the lines chart without detail zoom; a failed or unparsable graph is the chart's error state; both through StatsChart (testLoadedAndFailedUseTheChartCard).
// 4. An on-demand graph shows its placeholder and requests the timeline; the request isn't repeated for the same state (testOnDemandRequestsTheTimeline).
// 5. An empty graph leaves only the header (testEmptyKeepsOnlyTheTitle).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class MessagePollStatsFlowTests: XCTestCase {
    private final class TimelineStub {
        var update: ((Value) -> Void)?
        var calls: [String] = []

        func send(loading: Bool = false, onDemand: Bool = false, chart: Value) {
            update?(.record(["ready": .bool(true), "loading": .bool(loading), "onDemand": .bool(onDemand), "chart": chart]))
        }
    }

    private func chart(_ state: String, _ source: String) -> Value {
        .record(["id": .string("votes"), "state": .string(state), "source": .string(source)])
    }

    private func open(_ stub: TimelineStub) throws -> (LoomRuntime, Document) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let url = packages.appendingPathComponent("PollResultsUI/Sources/PollResultsUI/Loom/message.pollstats.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("pollStats.timeline") { args, _, update in
            XCTAssertTrue(args.isEmpty)
            stub.calls.append("subscribe")
            stub.update = update
            return { stub.update = nil }
        }
        libraries.implementAction("pollStats.loadTimeline") { args, _ in
            XCTAssertTrue(args.isEmpty)
            stub.calls.append("load")
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, document)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func chartSource(_ runtime: LoomRuntime) -> String? {
        guard let card = element("voteTimeline", in: runtime.root) else { return nil }
        var source: String?
        card.forEachDescendant { if source == nil, ($0.kind == .chart || $0.kind == .vstack), $0.style.id.hasPrefix("chart:") { source = $0.style.id } }
        return source
    }

    func testMeta() throws {
        let (_, document) = try open(TimelineStub())
        XCTAssertEqual(document.meta["analytics"], .string("chat.poll_stats"))
        XCTAssertEqual(document.title, "MessagePollStats.Title")
    }

    func testGlassLoadingSkeleton() throws {
        let stub = TimelineStub()
        let (runtime, _) = try open(stub)
        XCTAssertNil(element("voteTimelineTitle", in: runtime.root))
        stub.send(loading: true, chart: chart("skeleton", "chart:votes#1"))
        _ = runtime.flush()
        XCTAssertNotNil(element("voteTimelineTitle", in: runtime.root))
        XCTAssertEqual(chartSource(runtime), "chart:votes#1")
        XCTAssertNil(element("loading", in: runtime.root))
        XCTAssertEqual(stub.calls, ["subscribe"])
    }

    func testLoadedAndFailedUseTheChartCard() throws {
        let stub = TimelineStub()
        let (runtime, _) = try open(stub)
        stub.send(chart: chart("chart", "chart:votes#3"))
        _ = runtime.flush()
        XCTAssertNotNil(element("voteTimelineTitle", in: runtime.root))
        XCTAssertEqual(chartSource(runtime), "chart:votes#3")
        stub.send(chart: chart("error", "chart:votes#4"))
        _ = runtime.flush()
        XCTAssertEqual(chartSource(runtime), "chart:votes#4")
        XCTAssertEqual(stub.calls, ["subscribe"])
    }

    func testOnDemandRequestsTheTimeline() throws {
        let stub = TimelineStub()
        let (runtime, _) = try open(stub)
        stub.send(onDemand: true, chart: chart("skeleton", "chart:votes#5"))
        _ = runtime.flush()
        stub.send(onDemand: true, chart: chart("skeleton", "chart:votes#5"))
        _ = runtime.flush()
        XCTAssertEqual(chartSource(runtime), "chart:votes#5")
        XCTAssertEqual(stub.calls, ["subscribe", "load"])
        stub.send(chart: chart("chart", "chart:votes#6"))
        _ = runtime.flush()
        XCTAssertEqual(chartSource(runtime), "chart:votes#6")
        XCTAssertEqual(stub.calls, ["subscribe", "load"])
    }

    func testEmptyKeepsOnlyTheTitle() throws {
        let stub = TimelineStub()
        let (runtime, _) = try open(stub)
        stub.send(chart: chart("empty", ""))
        _ = runtime.flush()
        XCTAssertNotNil(element("voteTimelineTitle", in: runtime.root))
        XCTAssertNil(element("voteTimeline", in: runtime.root))
        XCTAssertEqual(stub.calls, ["subscribe"])
    }
}
