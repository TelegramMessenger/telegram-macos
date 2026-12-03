import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

final class NewsSearchFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the query is trimmed; an unchanged query sends no request; an empty query cancels the search, stops loading and clears the results",
        "a new query searches News with limit 50 after a 0.3 s delay, shows loading in the search field and keeps the previous posts until it answers",
        "only the answer to the current query is shown; a superseded request is cancelled",
        "no results shows the empty text; a failed search shows the error with Retry, which repeats the current query",
        "the post list follows the News display mode, per-row modes and expanded texts of the search scope",
        "read tracking follows the panel being visible and scrolled; dismissing the search stops tracking and the request",
    ]

    func testInitiallyBlankAndTrimsDeduplicatesAndDebouncesServerQueries() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.requests, [.null])
        XCTAssertEqual(flow.loading, false)
        XCTAssertNotEqual(flow.status, "posts")
        XCTAssertNil(flow.element("status"))
        flow.search(" \n\t ")
        XCTAssertEqual(flow.requests, [.null])

        flow.search(" \n city news \t")
        XCTAssertEqual(flow.requests, [.null, ["query": "city news", "attempt": 1]])
        XCTAssertEqual(flow.loading, true)
        XCTAssertNil(flow.element("status"))
        flow.search("city news")
        XCTAssertEqual(flow.requests.count, 2)
        XCTAssertEqual(flow.cancelled, [])
        XCTAssertEqual(flow.limits, [50, 50])
        XCTAssertEqual(flow.delays, [0.3, 0.3])
    }

    func testRetainsPreviousPostsWhileLoadingCancelsSupersededRequestsAndClearsEmptyQuery() throws {
        let flow = try Flow()
        flow.search("city")
        flow.reply(from: 1, attempt: 1, version: 1, status: "posts")
        XCTAssertEqual(flow.loading, false)
        XCTAssertNotNil(flow.element("posts"))
        XCTAssertEqual(flow.presentations, [[1]])

        flow.search("transit")
        XCTAssertEqual(flow.cancelled, [1])
        XCTAssertEqual(flow.loading, true)
        XCTAssertEqual(flow.status, "posts")

        flow.search("city")
        XCTAssertEqual(flow.cancelled, [1, 2])
        flow.reply(from: 1, attempt: 1, version: 2, status: "failed")
        XCTAssertEqual(flow.loading, true)
        XCTAssertEqual(flow.presentations, [[1]])
        XCTAssertEqual(flow.status, "posts")
        XCTAssertNil(flow.element("retry"))
        flow.reply(from: 3, attempt: 3, version: 3, status: "posts")
        XCTAssertEqual(flow.loading, false)
        XCTAssertEqual(flow.presentations, [[1], [3]])

        flow.search(" ")
        XCTAssertEqual(flow.cancelled, [1, 2, 3])
        XCTAssertEqual(flow.requests.last, .null)
        XCTAssertEqual(flow.loading, false)
        XCTAssertEqual(flow.presentations, [[1], [3], [.null]])
        flow.reply(from: 3, attempt: 3, version: 4, status: "posts")
        XCTAssertNotEqual(flow.status, "posts")
        XCTAssertNil(flow.element("status"))
        XCTAssertEqual(flow.presentations, [[1], [3], [.null]])
    }

    func testFailedQueryShowsRetryAndRetriesCurrentQueryWithSameLimitAndDelay() throws {
        let flow = try Flow()
        flow.search("park")
        flow.reply(from: 1, attempt: 1, version: 1, status: "failed")
        XCTAssertEqual(flow.loading, false)
        XCTAssertEqual(flow.element("status")?.style.text, "News.SearchController.LoadFailed")
        XCTAssertNotEqual(flow.status, "posts")

        flow.search("market")
        XCTAssertNotNil(flow.element("retry"))
        try flow.tap("retry")
        XCTAssertEqual(flow.requests.suffix(2), [["query": "market", "attempt": 2], ["query": "market", "attempt": 3]])
        XCTAssertEqual(flow.cancelled, [1, 2])
        XCTAssertEqual(flow.loading, true)
        XCTAssertEqual(flow.limits.last, 50)
        XCTAssertEqual(flow.delays.last, 0.3)
        flow.reply(from: 3, attempt: 3, version: 2, status: "posts")
        XCTAssertEqual(flow.loading, false)
        XCTAssertNil(flow.element("retry"))
        XCTAssertNil(flow.element("status"))
        XCTAssertEqual(flow.status, "posts")
        XCTAssertEqual(flow.presentations, [[1], [2]])
    }

    func testLiveMessageResolutionCanChangeEmptyResultsAndRefreshVisiblePostsForTheSameQuery() throws {
        let flow = try Flow()
        flow.search("festival")
        flow.reply(from: 1, attempt: 1, version: 1, status: "empty")
        XCTAssertEqual(flow.loading, false)
        XCTAssertEqual(flow.element("status")?.style.text, "News.SearchController.NoResults")
        XCTAssertNil(flow.element("retry"))
        XCTAssertNotEqual(flow.status, "posts")
        XCTAssertTrue(flow.runtime.handle("retry"))
        XCTAssertEqual(flow.requests.count, 2)

        flow.reply(from: 1, attempt: 1, version: 2, status: "posts")
        XCTAssertNil(flow.element("status"))
        XCTAssertEqual(flow.status, "posts")
        flow.reply(from: 1, attempt: 1, version: 3, status: "posts")
        XCTAssertEqual(flow.presentations, [[1], [2], [3]])
        XCTAssertEqual(flow.status, "posts")
        XCTAssertEqual(flow.loading, false)
        XCTAssertEqual(flow.cancelled, [])
    }

    func testNativePostViewportReceivesScopedPresentationAndReadTrackingAndDismissalCancels() throws {
        let flow = try Flow()
        flow.search("gallery")
        flow.reply(from: 1, attempt: 1, version: 1, status: "posts")
        XCTAssertTrue(flow.runtime.handle("presentation", [0, ["post-a": 1], ["post-b"]]))
        XCTAssertTrue(flow.runtime.handle("presentation", [1, ["post-a": 0], ["post-a", "post-b"]]))
        XCTAssertEqual(flow.layouts, [[0, ["post-a": 1], ["post-b"], 2], [1, ["post-a": 0], ["post-a", "post-b"], 2]])
        XCTAssertTrue(flow.runtime.handle("tracking", [true, false]))
        XCTAssertTrue(flow.runtime.handle("tracking", [true, true]))
        XCTAssertTrue(flow.runtime.handle("tracking", [false, false]))

        flow.search("another query")
        XCTAssertEqual(flow.loading, true)
        XCTAssertTrue(flow.runtime.handle("dismiss"))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.trackings, [[true, false], [true, true], [false, false], [false, false]])
        XCTAssertEqual(flow.cancelled, [1, 2])
        XCTAssertEqual(flow.loading, false)
        XCTAssertEqual(flow.status, "posts")
        flow.reply(from: 2, attempt: 2, version: 2, status: "failed")
        XCTAssertEqual(flow.presentations, [[1]])
        XCTAssertNil(flow.element("retry"))
    }

    func testPresentedPostsAreRowsKeyedByTheRowsSourceAndTheListKeepsTheBottomInset() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.rowSources, [])
        flow.search("city")
        flow.reply(from: 1, attempt: 1, version: 1, status: "posts")
        flow.publishRows([3, 1, 2])
        XCTAssertEqual(flow.rowSources, ["news-row:3", "news-row:1", "news-row:2"])
        XCTAssertNotNil(flow.element("posts"))
        XCTAssertNil(flow.element("status"))

        flow.publishRows([1, 4])
        XCTAssertEqual(flow.rowSources, ["news-row:1", "news-row:4"])

        XCTAssertTrue(flow.runtime.handle("insets", [.double(48)]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.runtime.value(of: "bottomInset"), .double(48))

        flow.search("park")
        flow.reply(from: 2, attempt: 2, version: 2, status: "empty")
        flow.publishRows([])
        XCTAssertEqual(flow.rowSources, [])
        XCTAssertEqual(flow.element("status")?.style.text, "News.SearchController.NoResults")
        XCTAssertEqual(flow.presentations, [[1], [2]])
        XCTAssertEqual(flow.rowSubscriptions, 1)
    }

    func testPostMenuIsBuiltWhenAskedAndItsPickRunsThroughTheFeed() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.ledgerMenuKeys, [])
        XCTAssertTrue(flow.runtime.handle("newsMenu", [.int(7)]))
        XCTAssertEqual(flow.ledgerMenuKeys, [.int(7)])
        XCTAssertEqual(flow.menuEvents, ["postMenu"])
        XCTAssertEqual(flow.menuItems.map { $0.title }, ["Open"])
        flow.pickMenu(0)
        XCTAssertEqual(flow.menuPicks, [[.int(7), .string("open")]])
    }

    func testClosingThePanelFreesTheSearchSessionAfterItsExitAndReopeningStartsAFreshOne() throws {
        let flow = try Flow()
        flow.search("city")
        flow.reply(from: 1, attempt: 1, version: 1, status: "posts")
        flow.publishRows([1, 2])
        XCTAssertEqual(flow.rowSubscriptions, 1)
        XCTAssertTrue(flow.hasRowsSubscription)
        XCTAssertTrue(flow.runtime.handle("searching", [.bool(false), .bool(true)]))
        XCTAssertTrue(flow.runtime.handle("searchPanel", [.bool(false), .bool(true)]))
        XCTAssertTrue(flow.runtime.handle("dismiss"))
        _ = flow.runtime.flush()
        XCTAssertTrue(flow.hasRowsSubscription)
        XCTAssertEqual(flow.status, "posts")
        XCTAssertTrue(flow.runtime.handle("searchClosed"))
        _ = flow.runtime.flush()
        XCTAssertFalse(flow.hasRowsSubscription)
        XCTAssertEqual(flow.runtime.value(of: "searchSession"), .int(0))
        XCTAssertEqual(flow.runtime.value(of: "searchRows"), .list([]))
        XCTAssertEqual(flow.status, "idle")

        XCTAssertTrue(flow.runtime.handle("searchOpen", [.int(2)]))
        XCTAssertTrue(flow.runtime.handle("searching", [.bool(true), .bool(false)]))
        XCTAssertTrue(flow.runtime.handle("searchPanel", [.bool(true), .bool(false)]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.rowSubscriptions, 2)
        XCTAssertTrue(flow.hasRowsSubscription)
        flow.search("city")
        XCTAssertEqual(flow.requests.last, ["query": "city", "attempt": 2])
    }

    func testAPanelReopenedBeforeTheExitEndsKeepsItsSession() throws {
        let flow = try Flow()
        XCTAssertTrue(flow.runtime.handle("searchPanel", [.bool(false), .bool(true)]))
        XCTAssertTrue(flow.runtime.handle("dismiss"))
        XCTAssertTrue(flow.runtime.handle("searchOpen", [.int(2)]))
        XCTAssertTrue(flow.runtime.handle("searchPanel", [.bool(true), .bool(true)]))
        XCTAssertTrue(flow.runtime.handle("searchClosed"))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.runtime.value(of: "searchSession"), .int(2))
        XCTAssertTrue(flow.hasRowsSubscription)
    }

    private final class Flow {
        let runtime: LoomRuntime
        private let ledger = Ledger()
        var hasRowsSubscription: Bool { ledger.rows != nil }

        private final class Ledger {
            var requests: [Value] = []
            var limits: [Int] = []
            var delays: [Double] = []
            var cancelled: [Int] = []
            var replies: [Int: (Value) -> Void] = [:]
            var presentations: [[Value]] = []
            var layouts: [[Value]] = []
            var trackings: [[Value]] = []
            var rows: ((Value) -> Void)?
            var rowSubscriptions = 0
            var menuKeys: [Value] = []
            var menuPicks: [[Value]] = []
            var menuEvents: [String] = []
            var menuItems: [LoomMenuItem] = []
            var menuReply: ((Value) -> Void)?
        }

        var requests: [Value] { ledger.requests }
        var limits: [Int] { ledger.limits }
        var delays: [Double] { ledger.delays }
        var cancelled: [Int] { ledger.cancelled }
        var presentations: [[Value]] { ledger.presentations }
        var layouts: [[Value]] { ledger.layouts }
        var trackings: [[Value]] { ledger.trackings }
        var rowSubscriptions: Int { ledger.rowSubscriptions }
        var ledgerMenuKeys: [Value] { ledger.menuKeys }
        var menuPicks: [[Value]] { ledger.menuPicks }
        var menuEvents: [String] { ledger.menuEvents }
        var menuItems: [LoomMenuItem] { ledger.menuItems }

        func pickMenu(_ index: Int) {
            ledger.menuReply?(ledger.menuItems[index].reply)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            _ = runtime.flush()
        }
        var rowSources: [String] {
            var sources: [String] = []
            func collect(_ element: Element) {
                if element.style.id.hasPrefix("news_post_"), let key = Int(element.style.id.dropFirst("news_post_".count)) { sources.append("news-row:\(key)") }
                element.children.forEach(collect)
            }
            for list in runtime.lazyForEaches {
                for index in 0..<list.rowCount {
                    if let row = runtime.realize(list, row: index) { collect(row) }
                }
            }
            return sources
        }
        var loading: Value? { runtime.value(of: "searchBusy") }
        var status: Value? { runtime.value(of: "searchStatus") }

        init() throws {
            let libraries = LoomTelegramLibraries.registry()
            NewsHomeDocument.registerDefaults(libraries)
            libraries.implementSource("newsSearch.results") { [ledger] args, _, update in
                ledger.requests.append(args[0])
                ledger.limits.append(args[1].asInt ?? 0)
                ledger.delays.append(args[2].asDouble ?? 0)
                guard case let .record(request) = args[0], let attempt = request["attempt"]?.asInt else { return {} }
                ledger.replies[attempt] = update
                return { ledger.cancelled.append(attempt) }
            }
            libraries.implementSource("newsSearch.rows") { [ledger] args, _, update in
                guard args[0].asInt != 0 else {
                    update(.list([]))
                    return {}
                }
                ledger.rowSubscriptions += 1
                ledger.rows = update
                update(.list([]))
                return { ledger.rows = nil }
            }
            libraries.implement("newsList.menu") { [ledger] args in
                ledger.menuKeys.append(args[0])
                return .list([.record(["title": .string("Open"), "id": .list([.string("open"), args[0]])])])
            }
            libraries.implementAction("newsList.menuPick") { [ledger] args, _ in ledger.menuPicks.append(args) }
            libraries.implementAction("ui.menu") { [ledger] args, call in
                ledger.menuEvents.append(args[0].text)
                ledger.menuReply = { call.send(args[0].text, [$0]) }
                ledger.menuItems = LoomMenuItem.parse(args[1])
            }
            libraries.implementAction("newsSearch.present") { [ledger] args, _ in ledger.presentations.append(args) }
            libraries.implementAction("newsSearch.layout") { [ledger] args, _ in ledger.layouts.append(args) }
            libraries.implementAction("newsSearch.track") { [ledger] args, _ in ledger.trackings.append(args) }
            runtime = try NewsHomeDocument.runtime(libraries: libraries)
            runtime.set("width", .int(520))
            runtime.set("height", .int(600))
            XCTAssertTrue(runtime.handle("searchOpen", [.int(1)]))
            XCTAssertTrue(runtime.handle("searching", [.bool(true), .bool(false)]))
            XCTAssertTrue(runtime.handle("searchPanel", [.bool(true), .bool(false)]))
            _ = runtime.flush()
        }

        func search(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(runtime.handle("search", [.string(text)]), file: file, line: line)
            _ = runtime.flush()
        }

        func reply(from sender: Int, attempt: Int, version: Int, status: String) {
            ledger.replies[sender]?(["attempt": .int(attempt), "version": .int(version), "status": .string(status)])
            _ = runtime.flush()
        }

        static func post(_ key: Int) -> Value {
            func list(_ values: [Double]) -> Value { .list(values.map(Value.double)) }
            var fields: [String: Value] = [:]
            fields["key"] = .int(key)
            fields["kind"] = .string("post")
            fields["mode"] = .string("compact")
            fields["height"] = .double(96)
            fields["width"] = .double(520)
            fields["avatar"] = .string("peer:42")
            fields["name"] = .string("Channel")
            fields["time"] = .string("11m")
            fields["text"] = .list([.record(["text": .string("Weekly news")])])
            fields["fontSize"] = .double(13)
            fields["header"] = .double(18)
            fields["active"] = .bool(false)
            fields["selected"] = .bool(false)
            fields["hides"] = .bool(false)
            fields["status"] = .string("")
            fields["statusIcon"] = .string("")
            fields["statusW"] = .double(16)
            fields["statusH"] = .double(16)
            fields["thumb"] = .string("")
            fields["thumbDuration"] = .string("")
            fields["thumbProtected"] = .bool(false)
            fields["thumbLabel"] = .string("")
            fields["thumbMatch"] = .string("news_thumb_\(key)")
            fields["leading"] = .list([])
            fields["trailing"] = .list([])
            fields["fading"] = .bool(false)
            fields["fadeAt"] = .double(0)
            fields["appearAt"] = .double(0)
            fields["appearDelay"] = .double(0.08)
            fields["label"] = .string("Channel")
            fields["value"] = .string("Weekly news")
            fields["morph"] = .record(["duration": .double(0)])
            fields["fresh"] = .null
            fields["x"] = .null
            fields["motion"] = .record([
                "appear": .record(["times": list([0, 1]), "duration": .double(0.7), "opacity": list([0, 1]), "y": list([12, 0])]),
                "appearDelay": .double(0.08), "fade": .double(0.16),
                "fresh": .record([
                    "lens": .record(["times": list([0, 1]), "duration": .double(0.6), "scale": list([1.3, 1])]),
                    "lensOpacity": .record(["times": list([0, 1]), "duration": .double(0.4), "opacity": list([0, 1])]),
                    "times": list([0, 0.1, 0.7, 1]), "duration": .double(5.6), "opacity": list([0, 1, 1, 0]),
                ]),
            ])
            return .record(LoomRecord(fields))
        }

        func publishRows(_ keys: [Int]) {
            ledger.rows?(.list(keys.map(Self.post)))
            _ = runtime.flush()
        }

        func realizeRows() {
            for list in runtime.lazyForEaches {
                for index in 0..<list.rowCount { runtime.realize(list, row: index) }
            }
        }

        func element(_ id: String) -> Element? {
            realizeRows()
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                for child in element.children {
                    if let found = find(child) { return found }
                }
                return nil
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }
    }
}
