import CoreGraphics
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class WidgetRecentPeersFlowTests: XCTestCase {
    private enum LegacyBehavior: String {
        case source = "The combined source tracks local recent peer lookups, engine popular peers, hidden-chat visibility, and appearance, with eight peers at most in each list."
        case tabs = "Popular is initially selected when available. Tabs appear in Popular, Recent, Both order, and each selects its own peer list."
        case fallback = "A live update switches Popular to Recent when popular empties and Recent to Popular when recent empties. Both lists empty leaves the title and search link available."
        case bothFallback = "Legacy bug not copied: legacy kept the Both section after one list emptied, which hid the Both tab and showed at most four recent peers with no tab selected. Loom moves Both to the list that is left."
        case mixed = "Both keeps the first four recent peers, then appends unique popular peers in order up to eight total."
        case navigation = "A peer tile opens that chat without closing the widget. The description link opens Quick Switcher."
        case lifecycle = "The live subscription is disposed with the widget."
    }

    private final class Calls {
        var publish: ((Value) -> Void)?
        var subscriptions: [[Value]] = []
        var disposed = 0
        var navigation: [[Value]] = []
        var search: [[Value]] = []
    }

    private final class Flow {
        let runtime: LoomRuntime
        let calls: Calls

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("WidgetUI/Sources/WidgetUI/Loom/widget.recentpeers.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let calls = Calls()
            self.calls = calls
            libraries.implementSource("widgetRecentPeers.data") { [weak calls] args, _, publish in
                calls?.subscriptions.append(args)
                calls?.publish = publish
                return { [weak calls] in calls?.disposed += 1 }
            }
            libraries.implementAction("navigate.chat") { [weak calls] args, _ in calls?.navigation.append(args) }
            libraries.implementAction("widgetRecentPeers.openSearch") { [weak calls] args, _ in calls?.search.append(args) }
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: try Document(data: compiled.encoded()), libraries: libraries, trust: .app)
            runtime.activateSources()
        }

        func update(recent: [Int] = [], favorite: [Int] = [], monochrome: Bool = false, bubbled: Bool = false) {
            func records(_ ids: [Int]) -> Value {
                .list(ids.map { .record(["id": .string(String($0)), "title": .string("Chat \($0)"), "avatar": .string("peer:\($0)")]) })
            }
            calls.publish?(.record(["favorite": records(favorite), "recent": records(recent), "monochrome": .bool(monochrome), "bubbled": .bool(bubbled)]))
            _ = runtime.flush()
        }

        var elements: [Element] {
            _ = runtime.flush()
            func flatten(_ element: Element) -> [Element] {
                [element] + element.children.flatMap(flatten)
            }
            return flatten(runtime.root)
        }

        var tabs: [String] { elements.map(\.style.id).filter { ["favorite", "recent", "both"].contains($0) } }
        var peers: [String] { elements.map(\.style.id).filter { $0.hasPrefix("peer-") } }
        var section: Value? { runtime.value(of: "section") }

        func element(_ id: String) throws -> Element {
            try XCTUnwrap(elements.first { $0.style.id == id }, id)
        }

        func tap(_ id: String) throws {
            let element = try element(id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        }
    }

    func testSectionTapsAndLiveListUpdates() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.calls.subscriptions, [[]], LegacyBehavior.source.rawValue)
        flow.update(recent: Array(1...8), favorite: Array(9...16))
        XCTAssertEqual(flow.tabs, ["favorite", "recent", "both"], LegacyBehavior.tabs.rawValue)
        XCTAssertEqual(flow.section, .string("favorite"))
        XCTAssertEqual(flow.peers, (9...16).map { "peer-\($0)" })
        try flow.tap("recent")
        XCTAssertEqual(flow.section, .string("recent"))
        XCTAssertEqual(flow.peers, (1...8).map { "peer-\($0)" })

        flow.update(recent: [8, 4], favorite: [9], monochrome: true, bubbled: true)
        XCTAssertEqual(flow.section, .string("recent"))
        XCTAssertEqual(flow.peers, ["peer-8", "peer-4"])
        let selected = try flow.element("recent")
        XCTAssertEqual(selected.style.background, .token("track"))
        XCTAssertEqual(selected.style.borderWidth, 1.5)
        XCTAssertEqual(try flow.element("favorite").style.borderWidth, 0)
        try flow.tap("favorite")
        XCTAssertEqual(flow.section, .string("favorite"))
        XCTAssertEqual(flow.peers, ["peer-9"])
        XCTAssertEqual(flow.calls.navigation, [])
        XCTAssertEqual(flow.calls.search, [])
    }

    func testBothPreservesOrderSkipsDuplicatesAndStopsAtEight() throws {
        let flow = try Flow()
        flow.update(recent: [1, 2, 3, 4, 5, 6], favorite: [3, 7, 7, 5, 8, 9, 10, 11])
        try flow.tap("both")
        XCTAssertEqual(flow.section, .string("both"))
        XCTAssertEqual(flow.peers, [1, 2, 3, 4, 7, 5, 8, 9].map { "peer-\($0)" }, LegacyBehavior.mixed.rawValue)
        flow.update(recent: [2], favorite: [3, 2, 4])
        XCTAssertEqual(flow.peers, ["peer-2", "peer-3", "peer-4"])
    }

    func testUnavailableTabsFallBackAndEmptyDataCanRecover() throws {
        let flow = try Flow()
        XCTAssertTrue(flow.tabs.isEmpty)
        XCTAssertTrue(flow.peers.isEmpty)
        flow.update(recent: [2])
        XCTAssertEqual(flow.section, .string("recent"), LegacyBehavior.fallback.rawValue)
        XCTAssertEqual(flow.tabs, ["recent"])
        flow.update(favorite: [1])
        XCTAssertEqual(flow.section, .string("favorite"))
        XCTAssertEqual(flow.tabs, ["favorite"])
        flow.update(recent: [2, 3, 4, 5, 6], favorite: [1])
        try flow.tap("both")
        flow.update(recent: [2, 3, 4, 5, 6])
        XCTAssertEqual(flow.section, .string("recent"), LegacyBehavior.bothFallback.rawValue)
        XCTAssertEqual(flow.peers, [2, 3, 4, 5, 6].map { "peer-\($0)" }, LegacyBehavior.bothFallback.rawValue)
        flow.update(recent: [2], favorite: [1])
        try flow.tap("both")
        flow.update(favorite: [1])
        XCTAssertEqual(flow.section, .string("favorite"), LegacyBehavior.bothFallback.rawValue)
        flow.update()
        XCTAssertTrue(flow.tabs.isEmpty, LegacyBehavior.fallback.rawValue)
        XCTAssertTrue(flow.peers.isEmpty, LegacyBehavior.fallback.rawValue)
        XCTAssertNoThrow(try flow.element("search-description"), LegacyBehavior.fallback.rawValue)
        flow.update(favorite: [7])
        XCTAssertEqual(flow.peers, ["peer-7"])
    }

    func testChatAndDescriptionOpenTheirDestinationsAndDispose() throws {
        let flow = try Flow()
        flow.update(favorite: [4_294_967_297])
        try flow.tap("peer-4294967297")
        XCTAssertEqual(flow.calls.navigation, [[.string("4294967297")]], LegacyBehavior.navigation.rawValue)
        XCTAssertEqual(flow.section, .string("favorite"))
        XCTAssertEqual(flow.peers, ["peer-4294967297"])
        flow.update()
        let description = try flow.element("search-description")
        flow.runtime.perform(action: try XCTUnwrap(description.style.onLink), on: description, arguments: [.string("search")])
        XCTAssertEqual(flow.calls.search, [[]])
        flow.runtime.stopSources()
        XCTAssertEqual(flow.calls.disposed, 1, LegacyBehavior.lifecycle.rawValue)
    }

    func testGridAndButtonPlacementMatchesLegacyMetrics() throws {
        let flow = try Flow()
        flow.update(recent: [9], favorite: Array(1...8))
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 320, height: 320))

        func frameInWidget(_ element: Element) -> CGRect {
            var frame = element.frame
            var parent = element.layoutParent
            while let ancestor = parent {
                frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
                parent = ancestor.layoutParent
            }
            return frame
        }

        let popular = try flow.element("favorite")
        XCTAssertEqual(frameInWidget(popular), CGRect(x: 15, y: 53, width: 90, height: 30))
        XCTAssertEqual(popular.children.first.map(frameInWidget)?.minY, 58)
        XCTAssertEqual(frameInWidget(try flow.element("recent")), CGRect(x: 115, y: 53, width: 90, height: 30))
        XCTAssertEqual(frameInWidget(try flow.element("both")), CGRect(x: 215, y: 53, width: 90, height: 30))
        for (id, x, y) in [(1, 15.0, 103.0), (4, 232.5, 103.0), (5, 15.0, 193.0), (8, 232.5, 193.0)] {
            let peer = try flow.element("peer-\(id)")
            XCTAssertEqual(frameInWidget(peer), CGRect(x: x, y: y, width: 72.5, height: 90))
            XCTAssertEqual(peer.children.first.map(frameInWidget), CGRect(x: x + 8, y: y, width: 56, height: 56))
            XCTAssertEqual(peer.children.dropFirst().first.map(frameInWidget)?.minY, y + 62)
        }
        XCTAssertEqual(frameInWidget(try flow.element("search-description")).maxY, 300)
    }
}
