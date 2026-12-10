import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class SelectStoryFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "loading row until the peer's story list and the album are both fully loaded",
        "a Try Again row when loading stopped without both lists; tapping it retries the list and the album",
        "a 3-per-row grid of the peer's stories, each with a selection check that reflects album membership or the pending choice",
        "supported stories keep their view count and live-photo badge while selection changes, and VoiceOver reads the duration and count",
        "tapping a story toggles it; adding past stories_album_stories_limit shows the SelectStory.LimitReached toast and changes nothing",
        "scrolling to the end loads the next page of the peer's stories",
        "Add Stories hands added and removed stories to the caller and closes; over the limit it shows the toast; with unloaded selections it keeps loading and stays open",
        "closing the modal stops the subscriptions and ignores later updates",
    ]

    private final class Recorder {
        var calls: [[Value]] = []
        var state: ((Value) -> Void)?
        var submitCall: LoomCall?
        var toggleCall: LoomCall?
    }

    private final class Fixture {
        let runtime: LoomRuntime
        let recorder: Recorder
        var calls: [[Value]] { recorder.calls }
        var submitCall: LoomCall? { recorder.submitCall }
        var toggleCall: LoomCall? { recorder.toggleCall }

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.select.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["presentation"], .string("modal"))
            XCTAssertEqual(document.meta["width"], .int(380))
            XCTAssertEqual(document.meta["widthState"], .string("width"))
            let recorder = Recorder()
            self.recorder = recorder
            libraries.implementSource("storySelect.state") { [unowned recorder] _, _, update in
                recorder.state = update
                return {}
            }
            libraries.implementAction("storySelect.toggle") { [unowned recorder] args, call in
                recorder.calls.append([.string("toggle")] + args)
                recorder.toggleCall = call
            }
            libraries.implementAction("storySelect.submit") { [unowned recorder] args, call in
                recorder.calls.append([.string("submit")] + args)
                recorder.submitCall = call
            }
            libraries.implementAction("storySelect.retry") { [unowned recorder] _, _ in recorder.calls.append([.string("retry")]) }
            libraries.implementAction("storySelect.loadMore") { [unowned recorder] _, _ in recorder.calls.append([.string("loadMore")]) }
            libraries.implementAction("ui.toast") { [unowned recorder] args, _ in recorder.calls.append([.string("toast")] + args) }
            libraries.implementAction("ui.done") { [unowned recorder] args, _ in recorder.calls.append([.string("done")] + args) }
            runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: ["Story.MyInput.Views_other": "%d views"]), lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
        }

        func push(_ record: Value) {
            recorder.state?(record)
            _ = runtime.flush()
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

    private func story(_ id: String, albumMember: Bool, membershipOverride: Bool? = nil, duration: Double? = nil, streamable: Bool = false, views: Int? = nil, spokenDuration: String? = nil, live: Bool = false) -> Value {
        .record([
            "id": .string(id), "hasThumbnail": .bool(true), "duration": duration.map(Value.double) ?? .null,
            "date": .string("Nov 21"), "streamable": .bool(streamable), "spokenDuration": spokenDuration.map(Value.string) ?? .null,
            "views": .string(views.map(String.init) ?? ""), "seenCount": views.map(Value.int) ?? .null, "live": .bool(live),
            "albumMember": .bool(albumMember), "membershipOverride": membershipOverride.map(Value.bool) ?? .null,
        ])
    }

    private func page(cached: Bool = false, loading: Bool = false) -> Value {
        ["peerId": 1, "isCached": .bool(cached), "isLoading": .bool(loading), "hasMore": false]
    }

    private func data(list: Value, album: Value, items: [Value] = [], backingScale: Double = 2) -> Value {
        ["folderId": 1, "peerId": 1, "list": list, "album": album, "items": .list(items),
         "backingScale": .double(backingScale)]
    }

    func testTileViewsAccessibilityAndSelection() throws {
        let fixture = try Fixture()
        let videoId = "1_0_1"
        let livePhotoId = "1_0_2"
        let photoId = "1_0_3"
        let details = "1 minute, 2 seconds, 0 views"

        for (selected, smoothText) in [(false, false), (true, false), (false, true)] {
            let items = [
                story(videoId, albumMember: !selected, membershipOverride: selected, duration: 62.9, streamable: true, views: 0, spokenDuration: "1 minute, 2 seconds"),
                story(livePhotoId, albumMember: false, live: true),
                story(photoId, albumMember: true),
                story("1_0_4", albumMember: false, duration: 7, views: 12),
            ]
            fixture.push(data(list: page(), album: page(), items: items, backingScale: smoothText ? 1 : 2))

            let tile = try XCTUnwrap(fixture.element(videoId))
            XCTAssertEqual(tile.style.accessibilityRole, "button")
            XCTAssertEqual(tile.style.accessibilityValue, .string(details))
            XCTAssertEqual(tile.style.accessibilitySelected, selected)
            XCTAssertEqual(tile.style.width, 114)
            XCTAssertEqual(tile.style.height, 154)
            XCTAssertEqual(fixture.element("row:0")?.style.height, 155)
            XCTAssertEqual(fixture.element("row:1")?.style.height, 155)
            let streamableDuration = try XCTUnwrap(fixture.element("duration.\(videoId)"))
            XCTAssertEqual(streamableDuration.style.text, "01:02")
            XCTAssertEqual(streamableDuration.style.cornerRadius, 8)
            XCTAssertEqual(streamableDuration.style.smoothFonts, smoothText)
            let videoDuration = try XCTUnwrap(fixture.element("duration.1_0_4"))
            XCTAssertEqual(videoDuration.style.text, "00:07")
            XCTAssertEqual(videoDuration.style.cornerRadius, 9.5)
            let views = try XCTUnwrap(fixture.element("views.\(videoId)"))
            XCTAssertTrue(views.children.contains { $0.style.image == "icon.storySearchViews" })
            XCTAssertTrue(views.children.contains { $0.style.text == "0" && $0.style.smoothFonts == smoothText })
            XCTAssertNil(fixture.element("views.\(livePhotoId)"))
            XCTAssertEqual(fixture.element("live.\(livePhotoId)")?.style.image, "icon.storySearchLivePhoto")
            XCTAssertNil(fixture.element("live.\(photoId)"))
            let checkbox = try XCTUnwrap(fixture.element("select.\(videoId)"))
            XCTAssertEqual(checkbox.style.image, "icon.chatGroupToggleUnselected")
            XCTAssertEqual(checkbox.style.checkmark, "icon.chatGroupToggleSelected")
            XCTAssertEqual(checkbox.style.value, selected ? 1 : 0)
        }

        fixture.runtime.set("width", .int(330))
        _ = fixture.runtime.flush()
        XCTAssertEqual(fixture.element(videoId)?.style.width, 97)
        XCTAssertEqual(fixture.element(videoId)?.style.height, 131)
        XCTAssertEqual(fixture.element("row:0")?.style.height, 132)
    }

    func testLoadingRetryGridToggleAndSubmit() throws {
        let fixture = try Fixture()
        let runtime = fixture.runtime
        fixture.push(data(list: page(cached: true, loading: true), album: page()))
        XCTAssertNotNil(fixture.element("loading"))
        XCTAssertNil(fixture.element("retry"))

        fixture.push(data(list: page(cached: true), album: page()))
        XCTAssertNil(fixture.element("loading"))
        try fixture.tap("retry")
        XCTAssertEqual(fixture.calls.last, [.string("retry")])

        let items = [story("1_0_1", albumMember: true), story("1_0_2", albumMember: false, duration: 12), story("1_0_3", albumMember: false), story("1_0_4", albumMember: true)]
        fixture.push(data(list: page(), album: page(), items: items))
        XCTAssertNotNil(fixture.element("row:0"))
        XCTAssertNotNil(fixture.element("row:1"))
        XCTAssertNotNil(fixture.element("1_0_4"))
        XCTAssertNil(fixture.element("retry"))

        try fixture.tap("1_0_2")
        XCTAssertEqual(fixture.calls.last, [.string("toggle"), .string("limitReached"), .string("1_0_2")])
        try XCTUnwrap(fixture.toggleCall).send("limitReached", [])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(fixture.calls.last, [.string("toast"), .string("SelectStory.LimitReached")])

        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(fixture.calls.last, [.string("loadMore")])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.calls.last, [.string("submit"), .string("submitted")])
        let submit = try XCTUnwrap(fixture.submitCall)
        submit.send("submitted", [.string("wait")])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(fixture.calls.last, [.string("submit"), .string("submitted")])
        submit.send("submitted", [.string("limit")])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(fixture.calls.last, [.string("toast"), .string("SelectStory.LimitReached")])
        submit.send("submitted", [.string("done")])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(fixture.calls.last, [.string("done"), .null])
    }
}
