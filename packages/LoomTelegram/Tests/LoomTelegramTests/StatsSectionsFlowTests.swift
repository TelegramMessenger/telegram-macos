import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StatsSectionsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "ChannelStatsSegmentController: a CatalinaStyledSegmentController in the bar's centre with Statistics, Boosts, Monetization and Stars, each only when its controller exists (onlyMonetization drops Statistics and Boosts)",
        "a click, Tab or a horizontal swipe switches the hosted child controller; each keeps its scroll position",
        "swipe-back only on the first section; the container is ready when the selected child is",
        "VoiceOver names the segment Statistics Sections",
        "ui.sections draws that bar as SegmentFitBar with 32 pt padding and its pill, a tab group named by the label, and a click selects the section through sectionsBar.select",
    ]

    func testSectionsMetaAndHostState() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StatisticsUI/Sources/StatisticsUI/Loom/stats.sections.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["sections"], .string("tabs"))
        XCTAssertNil(document.meta["done"])
        var publish: ((Value) -> Void)?
        libraries.implementSource("statsSections.available") { _, _, update in
            publish = update
            update(["stars", "statistics", "boosts"])
            return {}
        }
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        let spec = try XCTUnwrap(LoomSectionsSpec.parse(runtime.value(of: "tabs")))
        XCTAssertEqual(spec.titles, ["Stats.Statistics", "Stats.Boosts", "Stats.Stars"])
        XCTAssertEqual(spec.label, "VoiceOver.Stats.Sections")
        runtime.set("tabs", LoomSectionsSpec.selecting(2, in: runtime.value(of: "tabs")))
        XCTAssertFalse(runtime.handle("section", [.int(2)]), "the page has no section handler; the host switches the child itself")
        XCTAssertEqual(LoomSectionsSpec.parse(runtime.value(of: "tabs"))?.selected, 2)
        try XCTUnwrap(publish)(["monetization", "stars", "boosts", "statistics"])
        _ = runtime.flush()
        XCTAssertEqual(LoomSectionsSpec.parse(runtime.value(of: "tabs"))?.titles,
                       ["Stats.Statistics", "Stats.Boosts", "Stats.Monetization", "Stats.Stars"])
        XCTAssertEqual(LoomSectionsSpec.parse(runtime.value(of: "tabs"))?.selected, 2)
    }

    func testDefaultSectionsBarIsATabGroupThatSelectsSections() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/ui.sections.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("sectionsBar.tabs") { _, _, update in
            update(.record(["titles": .list([.string("Statistics"), .string("Boosts")]), "selected": .int(0), "label": .string("Statistics Sections")]))
            return {}
        }
        var selected: [Int] = []
        libraries.implementAction("sectionsBar.select") { args, _ in
            if let index = args.first?.asInt { selected.append(index) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var groups: [Element] = []
        var segments: [String] = []
        func visit(_ e: Element) {
            if e.style.accessibilityRole == "tabGroup" { groups.append(e) }
            if e.style.accessibilityRole == "radioButton", !e.style.accessibilityLabel.isEmpty { segments.append(e.style.accessibilityLabel) }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.style.accessibilityLabel, "Statistics Sections")
        XCTAssertEqual(segments, ["Statistics", "Boosts"])
        XCTAssertTrue(runtime.handle("select", [.string("tabs"), .int(1)]))
        _ = runtime.flush()
        XCTAssertEqual(selected, [1])
    }
}
