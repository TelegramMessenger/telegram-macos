import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class GroupStatsFlowTests: XCTestCase {
    private final class Flow {
        let runtime: LoomRuntime
        let environment = DefaultEnvironment(strings: [
            "Stats.GroupMembers": "Members",
            "Stats.ShowMore_other": "Show %d More",
            "Stats.GroupTopPosterMessages_other": "%d messages",
            "Stats.GroupTopPosterChars_other": "%d characters per message",
        ])
        var profileCalls: [Value] = []
        var peerRequests: [[Value]] = []
        var updateStats: ((Value) -> Void)?

        init(unavailable: Set<String> = []) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let path = root.appendingPathComponent("StatisticsUI/Sources/StatisticsUI/Loom/statistics.groups.loom")
            let source = try String(contentsOf: path, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: { name, _ in
                let module = path.deletingLastPathComponent().appendingPathComponent(name)
                return try LoomModuleSource(id: module.path, text: String(contentsOf: module, encoding: .utf8))
            }).encoded())
            runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            runtime.environment = environment

            libraries.implementSource("groupsStats.state") { [weak self] _, _, update in
                self?.updateStats = update
                return {}
            }
            libraries.implementSource("peers.get") { [weak self] args, _, update in
                let ids = args.first?.asList ?? []
                self?.peerRequests.append(ids)
                update(.list(ids.filter { !unavailable.contains($0.text) }.map { id in
                    .record(["id": id, "title": .string("Member " + id.text), "avatar": .string("peer:" + id.text)])
                }))
                return {}
            }
            libraries.implementAction("groupsStats.openProfile") { [weak self] args, _ in
                self?.profileCalls.append(contentsOf: args)
            }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.flush()
        }

        func update(_ fields: [String: Value]) throws {
            let defaults: [String: Value] = [
                "dates": ["start": "01.06.2026", "end": "08.06.2026"],
                "overview": [
                    "members": ["current": 1, "previous": 1, "value": "1", "deltaMagnitude": "0"],
                    "messages": ["current": 0],
                ],
                "charts": .record([:]),
                "posters": [],
                "admins": [],
                "inviters": [],
            ]
            try XCTUnwrap(updateStats)(.record(defaults.merging(fields) { _, new in new }))
            _ = runtime.flush()
        }

        func elements(_ root: Element? = nil) -> [Element] {
            let node = root ?? runtime.root!
            return [node] + node.children.flatMap { elements($0) }
        }

        func element(_ id: String) -> Element? {
            elements().first { $0.style.id == id }
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }
    }

    private func member(_ id: String, messageCount: Int = 24, hasTitle: Bool = true) -> Value {
        [
            "id": .string(id), "hasTitle": .bool(hasTitle), "messageCount": .int(messageCount), "averageChars": 43,
            "deletedCount": 3, "kickedCount": 1, "bannedCount": 0, "inviteCount": 2,
        ]
    }

    func testLoadingStatesTransitionIntoTheOverview() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("overview"))
        func skeleton(_ id: String, series: Int) -> Value {
            ["id": .string(id), "state": "skeleton", "source": .string("chart:\(id)#1"), "seriesCount": .int(series)]
        }
        try flow.update([
            "dates": .null,
            "charts": ["growthGraph": skeleton("growthGraph", series: 1), "membersGraph": skeleton("membersGraph", series: 2)],
        ])
        XCTAssertNotNil(flow.element("overview"))
        XCTAssertNotNil(flow.element("overviewTile0"))
        XCTAssertNotNil(flow.element("overviewTile3"))
        XCTAssertNotNil(flow.element("growthGraph"))
        XCTAssertNotNil(flow.element("membersGraph"))
        XCTAssertNil(flow.element("posters-1"))

        try flow.update([:])
        XCTAssertNotNil(flow.element("overview"))
        XCTAssertNotNil(flow.element("overviewTile0"))
        XCTAssertTrue(flow.elements().contains { $0.style.text == "Members" })
        XCTAssertNil(flow.element("overviewTile1"))
        XCTAssertNil(flow.element("growthGraph"))
        XCTAssertNil(flow.element("loading"))
    }

    func testRankingExpansionIsIndependentAndSurvivesUpdates() throws {
        let flow = try Flow()
        let ids = (1...12).map { String($0) }
        let ranking = Value.list(ids.map { member($0) })
        let stats: [String: Value] = ["posters": ranking, "admins": ranking, "inviters": ranking]
        try flow.update(stats)
        XCTAssertEqual(flow.peerRequests.last, ids.map(Value.string))
        XCTAssertNotNil(flow.element("posters-10"))
        XCTAssertNil(flow.element("posters-11"))

        let reveal = try XCTUnwrap(flow.element("reveal-posters"))
        XCTAssertTrue(flow.elements(reveal).contains { $0.style.text == "Show 2 More" })
        try flow.tap("reveal-posters")
        XCTAssertNil(flow.element("reveal-posters"))
        XCTAssertNotNil(flow.element("posters-12"))
        XCTAssertNil(flow.element("admins-12"))
        XCTAssertNil(flow.element("inviters-12"))

        try flow.tap("reveal-admins")
        try flow.update(stats.merging(["dates": ["start": "02.06.2026", "end": "09.06.2026"]]) { _, new in new })
        XCTAssertNotNil(flow.element("posters-12"))
        XCTAssertNotNil(flow.element("admins-12"))
        XCTAssertNil(flow.element("inviters-12"))
        try flow.tap("reveal-inviters")
        try flow.tap("inviters-12")
        XCTAssertEqual(flow.profileCalls, ["12"])
        XCTAssertEqual(flow.runtime.value(of: "expanded"), .record(["posters": .bool(true), "admins": .bool(true), "inviters": .bool(true)]))
    }

    func testRankingsKeepServerOrderAndSkipUnknownPeers() throws {
        let flow = try Flow(unavailable: ["7"])
        let rows = [
            member("823456789012345678"), member("7"), member("3"), member("-2"), member("-19"),
            member("823456789012345677"), member("11", messageCount: 0), member("12", hasTitle: false),
        ]
        try flow.update(["posters": .list(rows)])
        XCTAssertEqual(flow.peerRequests.last, ["-19", "-2", "3", "7", "823456789012345677", "823456789012345678"])
        XCTAssertEqual(flow.elements().map(\.style.id).filter { $0.hasPrefix("posters-") },
                       ["posters-823456789012345678", "posters-3", "posters--2", "posters--19", "posters-823456789012345677"])
        XCTAssertNil(flow.element("reveal-posters"))
        let row = try XCTUnwrap(flow.element("posters-823456789012345678"))
        XCTAssertTrue(flow.elements(row).contains { $0.style.text == "24 messages, 43 characters per message" })
        try flow.tap("posters-823456789012345678")
        XCTAssertEqual(flow.profileCalls, ["823456789012345678"])
    }

    func testChartRevisionsRenderInTheSameCard() throws {
        let flow = try Flow()
        func graph(_ state: String, _ version: Int) -> Value {
            ["id": "growthGraph", "state": .string(state), "source": .string("chart:growthGraph#\(version)")]
        }
        for (state, version) in [("skeleton", 1), ("chart", 2), ("error", 3)] {
            try flow.update(["charts": ["growthGraph": graph(state, version)]])
            let chart = try XCTUnwrap(flow.element("growthGraph"))
            XCTAssertTrue(flow.elements(chart).contains { $0.kind == .chart && $0.style.id == "chart:growthGraph#\(version)" })
        }
        try flow.update(["charts": ["growthGraph": graph("empty", 4)]])
        XCTAssertNil(flow.element("growthGraph"))
        XCTAssertTrue(flow.profileCalls.isEmpty)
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
        let flow = try Flow()
        try flow.update([:])
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 1000, height: 500))
        let first = try XCTUnwrap(flow.element("overviewTile0"))
        XCTAssertEqual(absoluteMinX(first), 200)
    }
}
