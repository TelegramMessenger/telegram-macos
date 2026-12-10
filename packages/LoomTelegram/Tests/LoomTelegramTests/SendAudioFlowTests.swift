import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-210):
// - Modal titled SendAudio.Title, fixed height 500, close button in the left header, analytics screen chat.attach.audio
// - Right header search button (accessibility VoiceOver.Common.Search) toggles the search field, focuses it on show, and clears query/results on hide
// - Search field cancel (SearchView state .None, Escape or blur while empty) hides the search field and clears query/results
// - Typing a query searches visible music across chats (searchMessages tags .music, trimmed query, HiddenChats visibility filter) plus music_search_username bot inline results for queries of 3+ characters, merged without duplicate ids
// - While a query waits for results a progress spinner is shown; an empty result shows the duck_empty animation
// - Without a query: Select From Files row, Saved Music section (ProfileSavedMusicContext), Shared Audio section (searchMessages tags .music, visible chats only)
// - A loading row is shown until both saved music and shared audio have loaded; when both loaded and empty the duck_empty animation is shown
// - Scrolling to the bottom loads more saved music and shared audio, or more search results while searching
// - Select From Files opens the audio file panel (mp3, m4a, aac, flac, ogg, wav, opus, multiple), sends the paths to showPreviewSender and closes; cancel keeps the modal open
// - Clicking a track's thumbnail plays it in the inline audio player, or toggles play/pause when it is the current song
// - Clicking a track sends the file (chatInteraction.sendMedias) and closes the modal
// - Each track's context menu has SendAudio.Send which sends the track and closes the modal
// - Rows reflect the shared player's current track and playing state

final class SendAudioFlowTests: XCTestCase {
    private final class Flow {
        let runtime: LoomRuntime
        var calls: [[Value]] = []
        var result: Value?
        var selectedFiles: [Value]?
        var publishBrowse: ((Value) -> Void)?
        var publishSearch: ((Value) -> Void)?
        var publishPlayback: ((Value) -> Void)?
        var cancelledQueries: [String] = []

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.sendaudio.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.lazyAllowed = false

            libraries.implementSource("sendAudio.browse") { [weak self] _, _, update in
                self?.publishBrowse = update
                return {}
            }
            libraries.implementSource("sendAudio.search") { [weak self] args, _, update in
                let query = args[0].text
                self?.calls.append(["search", .string(query)])
                self?.publishSearch = update
                update(["query": .string(query), "tracks": .null])
                return { [weak self] in self?.cancelledQueries.append(query) }
            }
            libraries.implementSource("sendAudio.playback") { [weak self] _, _, update in
                self?.publishPlayback = update
                return {}
            }
            for (name, label) in [("sendAudio.preview", "preview"), ("sendAudio.loadMore", "loadMore"), ("ui.focus", "focus")] {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.calls.append([.string(label)] + args)
                }
            }
            libraries.implementAction("sendAudio.pickFiles") { [weak self] _, call in
                self?.calls.append(["pickFiles"])
                if let paths = self?.selectedFiles {
                    call.send("filesSelected", [.list(paths)])
                }
            }
            libraries.implementAction("ui.menu") { [weak self] args, call in
                self?.calls.append(["menu"] + args)
                if let item = args[1].asList?.first, case let .record(fields) = item, let id = fields["id"] {
                    call.send(args[0].text, [id])
                }
            }
            libraries.implementAction("ui.done") { [weak self] args, _ in
                self?.result = args.first
            }
            runtime.libraries = libraries
            runtime.activateSources()
            flush()
        }

        func flush() { _ = runtime.flush() }

        func waitForReplies() {
            let drained = XCTestExpectation(description: "Loom event replies")
            DispatchQueue.main.async { drained.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [drained], timeout: 1), .completed)
            flush()
        }

        func row(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String, menu: Bool = false) throws {
            let row = try XCTUnwrap(row(id), id)
            runtime.perform(action: try XCTUnwrap(menu ? row.style.onMenu : row.style.onTap, id), on: row)
            flush()
        }

        func handle(_ event: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, args))
            flush()
        }

        func query(_ query: String) {
            runtime.set("query", .string(query))
            flush()
        }

        func browse(saved: [Value] = [], shared: [Value]? = [], savedLoading: Bool = false) {
            publishBrowse?(["saved": .list(saved), "shared": shared.map(Value.list) ?? .null, "savedLoading": .bool(savedLoading)])
            flush()
        }

        func search(_ query: String, tracks: [Value]) {
            publishSearch?(["query": .string(query), "tracks": .list(tracks)])
            flush()
        }

        func track(_ id: String, resource: String = "test-resource") -> Value {
            ["id": .string(id), "title": "Track", "performer": "Artist", "duration": 186, "resource": .string(resource)]
        }
    }

    func testBrowseLoadingEmptyAndPagination() throws {
        let flow = try Flow()
        XCTAssertNotNil(flow.row("browse_loading"))
        XCTAssertNotNil(flow.row("select_from_files"))
        flow.browse()
        XCTAssertNil(flow.row("browse_loading"))
        XCTAssertNotNil(flow.row("empty"))
        flow.browse(saved: [flow.track("saved_1")], shared: [flow.track("shared_2")])
        XCTAssertNil(flow.row("empty"))
        XCTAssertNotNil(flow.row("saved_1"))
        XCTAssertNotNil(flow.row("shared_2"))
        flow.handle("loadMore", [.string("list")])
        XCTAssertEqual(flow.calls.last, ["loadMore", false])
    }

    func testPreviewAndSendHaveSeparateTargets() throws {
        let flow = try Flow()
        flow.browse(saved: [flow.track("saved_1")])
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 340, height: 500))
        let track = try XCTUnwrap(flow.row("saved_1"))
        let preview = try XCTUnwrap(flow.row("saved_1_preview"))
        XCTAssertEqual(track.frame.height, 64)
        XCTAssertEqual(preview.frame, CGRect(x: 14, y: 12, width: 40, height: 40))
        try flow.tap("saved_1_preview")
        XCTAssertEqual(flow.calls.last, ["preview", "saved_1"])
        XCTAssertNil(flow.result)
        flow.publishPlayback?(["resource": "test-resource", "phase": "playing"])
        flow.flush()
        XCTAssertEqual(flow.runtime.value(of: "playback"), ["resource": "test-resource", "phase": "playing"])
        try flow.tap("saved_1")
        XCTAssertEqual(flow.result, ["track": "saved_1"])
    }

    func testContextMenuSendsSelectedTrack() throws {
        let flow = try Flow()
        flow.browse(shared: [flow.track("shared_2")])
        try flow.tap("shared_2", menu: true)
        flow.waitForReplies()
        XCTAssertEqual(flow.calls.last, ["menu", "sendTrack", [["title": "SendAudio.Send", "id": "shared_2", "icon": "menu_send_now"]]])
        XCTAssertEqual(flow.result, ["track": "shared_2"])
    }

    func testFilePickerCancelsOrReturnsMultiplePaths() throws {
        let flow = try Flow()
        try flow.tap("select_from_files")
        XCTAssertEqual(flow.calls.last, ["pickFiles"])
        XCTAssertNil(flow.result)
        flow.selectedFiles = ["/recordings/one.mp3", "/recordings/two.ogg"]
        try flow.tap("select_from_files")
        flow.waitForReplies()
        XCTAssertEqual(flow.result, ["paths": ["/recordings/one.mp3", "/recordings/two.ogg"]])
    }

    func testQueryChangesCancelOldSourceAndRestoreBrowse() throws {
        let flow = try Flow()
        flow.browse(saved: [flow.track("saved_1")])
        flow.handle("rightButton")
        XCTAssertNotNil(flow.row("search"))
        XCTAssertEqual(flow.calls.last, ["focus", "search"])
        flow.query("night")
        XCTAssertNotNil(flow.row("search_loading"))
        XCTAssertNil(flow.row("select_from_files"))
        flow.handle("loadMore", [.string("list")])
        XCTAssertEqual(flow.calls.last, ["loadMore", true])
        flow.search("night", tracks: [flow.track("search_2")])
        XCTAssertNil(flow.row("search_loading"))
        XCTAssertNotNil(flow.row("search_2"))
        try flow.tap("search_2_preview")
        XCTAssertEqual(flow.calls.last, ["preview", "search_2"])
        let oldSearch = flow.publishSearch
        flow.query("nothing")
        oldSearch?(["query": "night", "tracks": [flow.track("search_2")]])
        flow.flush()
        XCTAssertEqual(flow.cancelledQueries, ["", "night"])
        XCTAssertNil(flow.row("search_2"))
        XCTAssertNotNil(flow.row("search_loading"))
        flow.search("nothing", tracks: [])
        XCTAssertNil(flow.row("search_loading"))
        XCTAssertNotNil(flow.row("empty"))
        flow.handle("rightButton")
        XCTAssertEqual(flow.runtime.value(of: "query"), "")
        XCTAssertEqual(flow.runtime.value(of: "showSearch"), false)
        XCTAssertEqual(flow.cancelledQueries, ["", "night", "nothing"])
        XCTAssertNil(flow.row("search"))
        XCTAssertNotNil(flow.row("saved_1"))
        XCTAssertNil(flow.result)
    }

    func testModalMetaLoadingRowAndEmptyFileSelection() throws {
        let flow = try Flow()
        let document = flow.runtime.document
        XCTAssertEqual(document.title, "SendAudio.Title")
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["fixedHeight"], .int(500))
        XCTAssertEqual(document.meta["analytics"], .string("chat.attach.audio"))
        XCTAssertEqual(document.meta["rightButton"], .string("searchButton"))
        XCTAssertEqual(flow.runtime.value(of: "searchButton"), ["image": "icon.audioSearch", "label": "VoiceOver.Common.Search"])
        flow.browse(saved: [flow.track("saved_1")], savedLoading: true)
        XCTAssertNotNil(flow.row("saved_1"))
        XCTAssertNotNil(flow.row("browse_loading"))
        XCTAssertNil(flow.row("empty"))
        flow.runtime.handle("filesSelected", [.list([])])
        flow.flush()
        XCTAssertNil(flow.result)
    }
}
