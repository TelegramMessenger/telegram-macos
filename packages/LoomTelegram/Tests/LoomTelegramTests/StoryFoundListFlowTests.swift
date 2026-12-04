import CoreGraphics
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class StoryFoundListFlowTests: XCTestCase {
    private final class Recorder {
        var calls: [[Value]] = []
        var results: ((Value) -> Void)?
        var venue: ((Value) -> Void)?
        var confirmation: LoomCall?
    }

    private final class Fixture {
        let runtime: LoomRuntime
        let recorder = Recorder()

        init(coordinate: Value = .null) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.search_results.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["presentation"], .string("modal"))
            XCTAssertEqual(document.meta["width"], .int(350))
            libraries.implementSource("storySearch.results") { [weak recorder] _, _, update in
                recorder?.results = update
                return {}
            }
            libraries.implementSource("storySearch.venueDetails") { [weak recorder] _, _, update in
                recorder?.venue = update
                return {}
            }
            libraries.implementAction("storySearch.loadMore") { [weak recorder] _, _ in recorder?.calls.append([.string("loadMore")]) }
            libraries.implementAction("storySearch.open") { [weak recorder] args, _ in recorder?.calls.append([.string("open")] + args) }
            libraries.implementAction("ui.confirm") { [weak recorder] args, call in
                recorder?.calls.append([.string("confirm")] + args)
                recorder?.confirmation = call
            }
            libraries.implementAction("navigate.link") { [weak recorder] args, _ in recorder?.calls.append([.string("link")] + args) }
            runtime = LoomRuntime(document: document, initialState: ["coordinate": coordinate], lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
        }

        @discardableResult
        func page(_ items: [Value] = [], loading: Bool = false, hasCache: Bool = true, hasMore: Bool = false, total: Int = 0) -> Value {
            let page: Value = .record([
                "ready": .bool(true), "loading": .bool(loading), "hasCache": .bool(hasCache),
                "hasMore": .bool(hasMore), "totalCount": .int(total), "items": .list(items),
            ])
            recorder.results?(page)
            _ = runtime.flush()
            return page
        }

        func element(_ id: String, in element: Element? = nil) -> Element? {
            guard let element = element ?? runtime.root else { return nil }
            if element.style.id == id { return element }
            return element.children.lazy.compactMap { self.element(id, in: $0) }.first
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        }
    }

    func testHashtagResultsKeepTheSameViewerListAndLoadMoreFromTheFooterOrScroll() throws {
        let fixture = try Fixture()
        let runtime = fixture.runtime
        XCTAssertTrue(runtime.handle("appear"))
        fixture.page(loading: true, hasCache: false, hasMore: true)
        XCTAssertNotNil(fixture.element("loading"))
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(fixture.recorder.calls, [[.string("loadMore")]])

        let stories: [Value] = ["alice-1", "bob-1", "alice-2", "bob-2"].map { id in
            .record([
                "id": .string(id), "thumbnail": .string("media:\(id)"), "avatar": .string("peer:1"),
                "author": .string("Author"), "date": .string("Nov 21"), "duration": .int(65),
                "streamable": .bool(true), "durationSpeech": .string("1 minute, 5 seconds"), "views": .int(12), "viewsText": .string("12"),
                "privacy": .null, "livePhoto": .bool(false),
            ])
        }
        fixture.page(stories, hasMore: true, total: 14)
        let root = try XCTUnwrap(runtime.root)
        let layout = LayoutEngine(measurer: FixedMeasurer())
        layout.layout(root, in: CGSize(width: 350, height: 500))
        XCTAssertEqual(fixture.element("alice-1")?.frame.size, CGSize(width: 117, height: 158))
        XCTAssertEqual(fixture.element("bob-1")?.frame.minX, 117)
        XCTAssertEqual(fixture.element("bob-2")?.frame.minX, 0)
        XCTAssertEqual(fixture.element("row:1")?.frame.minY, 159)
        layout.layout(root, in: CGSize(width: 330, height: 500))
        XCTAssertEqual(fixture.element("alice-1")?.frame.width, 110)
        XCTAssertEqual(fixture.element("bob-2")?.frame.minX, 0)
        try fixture.tap("bob-2")
        try fixture.tap("loadMore")
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(fixture.recorder.calls, [[.string("loadMore")], [.string("open"), .string("bob-2")], [.string("loadMore")], [.string("loadMore")]])
        let final = fixture.page(stories, total: 4)
        XCTAssertNil(fixture.element("loadMore"))
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertEqual(fixture.recorder.calls.count, 4)
        XCTAssertEqual(runtime.value(of: "results"), final)
        XCTAssertEqual(runtime.value(of: "share"), .record(["image": .string("icon.storySearchShare"), "label": .string("VoiceOver.Common.Share"), "hidden": .bool(true)]))
    }

    func testVenueConfirmsBeforeOpeningMapsAndRendersRetryThenEmpty() throws {
        let coordinate: Value = .record(["latitude": .double(37.7749), "longitude": .double(-122.4194)])
        let fixture = try Fixture(coordinate: coordinate)
        let runtime = fixture.runtime
        XCTAssertTrue(runtime.handle("appear"))
        fixture.recorder.venue?(.record(["city": .string("San Francisco"), "street": .string("Market Street"), "distance": .string("2 km")]))
        fixture.page(hasCache: false, hasMore: true)
        XCTAssertNotNil(fixture.element("map"))
        XCTAssertNotNil(fixture.element("locationCount"))
        XCTAssertEqual(fixture.element("status")?.style.text, "UnknownError")
        try fixture.tap("loadMore")
        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertEqual(fixture.recorder.calls, [
            [.string("loadMore")], [.string("loadMore")],
            [.string("confirm"), .string("openMaps"), .null, .string("LocationPreview.OpenInMaps"), .string("InAppLinks.Confirm.OpenExternal.OK"), .bool(false)],
        ])
        try XCTUnwrap(fixture.recorder.confirmation).send("openMaps", [])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(fixture.recorder.calls.last, [.string("link"), .string("https://maps.google.com/maps?q=37.774900,-122.419400")])
        let final = fixture.page()
        XCTAssertEqual(fixture.element("status")?.style.text, "Stories.FoundList.NotFound")
        XCTAssertNil(fixture.element("loadMore"))
        XCTAssertEqual(runtime.value(of: "results"), final)
    }
}
