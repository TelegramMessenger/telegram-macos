import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PeerMediaPhotosFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the photos and videos (or GIFs) of the chat or topic load in pages of ten screens, newest first, grouped by month: a header row before every month but the first, square tiles with one 1 pt line between rows, columns from the width (90 pt minimum, at most 7), a month's first row aligned to the right so later pages never reflow it (peerMediaMonthEntries with PeerMediaGridHint, PeerMediaGridLayoutTests): testGridRowsHeadersTilesAndBackground",
        "the screen size drives the column count, tile size and page size (the library follows the page's frame, as legacy viewDidResized): testTileSizeComesFromTheLibrary",
        "scrolling to the end loads older history, back to the top newer history (laterId/earlierId, the jump to the newest window, 0.2 s coalescing, FillHole re-requests in PeerMediaPhotosLoomLibrary as legacy); while a search query is active the end loads more results instead, and fixed external results never page: testScrollingPagesHistoryOrSearchResults",
        "tapping a tile opens the media viewer with zoom from the tile, rich messages paging their expanded media; showing a message from the viewer focuses it in the chat (PeerMediaPhotosLoomLibrary.open): testTapOpensTheViewer",
        "18+ media: shown at once when the account allows it; age verification first when the user may turn it on and the server needs it; otherwise the 18+ confirmation, with the Always show 18+ media checkbox when the user may turn it on, which turns it on for all devices (updateRemoteContentSettingsConfiguration) before opening: testSensitiveMediaGates",
        "in selection mode a press toggles the tile at once and a drag paints the first state over other tiles, through the container's ChatInteraction: testSelectionPressAndDrag",
        "the context menu: Forward when the message can be forwarded, Show Message, Save As... for photos and files unless copy-protected or still processing (HLS videos: Save Video with Original for Premium and each quality), then a separator and Delete when it can be deleted: testContextMenuItemsAndActions",
        "videos show their duration, live photos the live badge, GIFs autoplay and spoilered or sensitive media draw their spoiler through the hosted media cell, the selection circle shows in selection mode, media without a preview shows Unsupported: testTileBadgesNativeCellsAndSelection",
        "a spoilered square still in the profile grid (not sensitive, copy-protected, expiring or live) draws its blurred preview stretched over the tile with the MediaInkView dust in a 4 pt rounded clip over it, keeps both through selection and shows the selection circle over the dust; ordinary tiles keep their elements: testSpoilerStillDrawsBlurAndDustThroughSelection",
        "a non-square spoilered still keeps the full-tile underlay and blur geometry, the 1 pt gutter and the continuous 4 pt dust clip: testNonSquareSpoilerStillUsesFullTileDecodeAndInsetClip",
        "an empty chat shows the empty state (icon and Peer.Media.SharedMediaEmptyList), nothing while loading: testEmptyStateOnlyAfterLoading",
        "in a profile or with a profile theme the background is clear and month headers use the theme's gray text: testGridRowsHeadersTilesAndBackground",
        "the search band (PeerMediaSearchable: setSearchValue, toggleSearch, mediaSearchValue with loading) and onTheTop for the container go through PeerMediaPhotosPage; a changed search scrolls back to the top (PeerMediaPhotosLoomLibrary)",
        "analytics screen peer_info.media.photos or peer_info.media.gifs by tag (host meta)",
    ]

    private final class Fixture {
        var publish: ((Value) -> Void)?
        var menu: [LoomMenuItem] = []
        var choose: ((Value) -> Void)?
        var confirm: (() -> Void)?
        var confirmOption: ((Bool) -> Void)?
        var calls: [(String, [Value])] = []
        var sensitivity: Value = .record(["enabled": .bool(false), "canAdjust": .bool(true), "needVerification": .bool(false)])
        var stopped = false

        func runtime(width: Int = 600, strings: [String: String] = [:]) throws -> LoomRuntime {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.photos.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("peerMediaPhotos.state") { [weak self] _, _, publish in
                self?.publish = publish
                return { [weak self] in self?.stopped = true }
            }
            libraries.implement("peerMediaPhotos.sensitivity") { [weak self] _ in
                self?.sensitivity ?? .null
            }
            let actions = ["page", "searchMore", "select", "dragSelection", "open", "verifyAge", "showSensitive", "forward", "showMessage", "save", "delete"].map { "peerMediaPhotos.\($0)" }
            for name in actions {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.calls.append((name, args))
                }
            }
            libraries.implementAction("ui.menu") { [weak self] args, call in
                self?.calls.append(("ui.menu", []))
                self?.menu = LoomMenuItem.parse(args[1])
                self?.choose = { call.send(args[0].text, [$0]) }
            }
            libraries.implementAction("ui.confirm") { [weak self] args, call in
                self?.calls.append(("ui.confirm", args))
                self?.confirm = { call.send(args[0].text, []) }
            }
            libraries.implementAction("ui.confirmOption") { [weak self] args, call in
                self?.calls.append(("ui.confirmOption", args))
                self?.confirmOption = { call.send(args[0].text, [.bool($0)]) }
            }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["widthState"], .string("width"))
            let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: ["width": .int(width)], lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            return runtime
        }

        var names: [String] { calls.map(\.0) }

        func drainEvents() {
            let delivered = XCTestExpectation(description: "Loom event delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
        }

        func pick(_ index: Int) throws {
            let choice = try XCTUnwrap(choose)
            choice(try XCTUnwrap(menu.dropFirst(index).first).reply)
            drainEvents()
        }
    }

    private func item(_ id: String, kind: String = "photo", animated: Bool = false, video: Bool? = nil, native: Bool = false, spoiler: Bool = false, fullTileSpoiler: Bool = false, seconds: Int = 0, live: Bool = false, sensitive: Bool = false, forward: Bool = true, save: String = "image", qualities: Value = .null, delete: Bool = true) -> Value {
        .record([
            "id": .string(id), "thumbnail": .bool(kind != "unsupported" && (!native || spoiler)),
            "spoilerWidth": spoiler ? .int(fullTileSpoiler ? 160 : 90) : .null,
            "spoilerHeight": spoiler ? .int(90) : .null,
            "seconds": kind == "video" || kind == "gif" ? .int(seconds) : .null,
            "streamable": .bool(true), "imageVideo": .bool(live), "secret": .bool(false),
            "animated": .bool(animated || kind == "gif"), "video": .bool(video ?? (kind == "video" || kind == "gif")),
            "date": .string("November 21, 2026 at 11:00 AM"), "sensitive": .bool(sensitive),
            "forward": .bool(forward), "media": save.isEmpty ? .null : .string(save),
            "qualities": qualities, "delete": .bool(delete),
        ])
    }

    private func line(_ id: String, gap: Int = 0, _ items: [Value]) -> Value {
        .record(["id": .string("line.\(id)"), "date": .string(""), "gap": .int(gap), "items": .list(items)])
    }

    private func header(_ id: String, _ text: String) -> Value {
        .record(["id": .string("date.\(id)"), "date": .string(text), "items": .list([])])
    }

    private func snapshot(_ rows: [Value], loading: Bool = false, searching: Bool = false, external: Bool = false, selecting: Bool = false, selected: [String] = [], tile: Int = 87, transparent: Bool = false, dateColor: String = "") -> Value {
        .record([
            "ready": .bool(true), "loading": .bool(loading), "query": .string(searching ? "photos" : ""), "external": .bool(external),
            "selected": selecting ? .record(LoomRecord(Dictionary(uniqueKeysWithValues: selected.map { ($0, Value.bool(true)) }))) : .null,
            "tile": .int(tile), "embedded": .bool(transparent), "dateColor": dateColor.isEmpty ? .null : .string(dateColor),
            "rows": .list(rows),
        ])
    }

    private func layout(_ runtime: LoomRuntime, width: CGFloat = 600) {
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 500))
    }

    private func descendant(_ element: Element, id: String) -> Element? {
        if element.style.id == id { return element }
        for child in element.children {
            if let match = descendant(child, id: id) { return match }
        }
        return nil
    }

    private func perform(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let element = try XCTUnwrap(descendant(runtime.root, id: id), id)
        let action = try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap, id)
        runtime.perform(action: action, on: element)
    }

    func testGridRowsHeadersTilesAndBackground() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot([line("1", gap: 2, [item("1"), item("2")]), header("10", "OCTOBER 2026"), line("3", [item("3"), item("4"), item("5")])]))
        layout(runtime)
        XCTAssertEqual(descendant(runtime.root, id: "line.1")?.frame.height, 88)
        XCTAssertEqual(descendant(runtime.root, id: "1")?.frame.size, CGSize(width: 87, height: 87))
        XCTAssertEqual(descendant(runtime.root, id: "1")?.frame.minX, 174)
        XCTAssertEqual(descendant(runtime.root, id: "art.1")?.frame.size, CGSize(width: 86, height: 87))
        XCTAssertEqual(descendant(runtime.root, id: "art.1")?.style.image, "media:1")
        XCTAssertEqual(descendant(runtime.root, id: "3")?.frame.minX, 0)
        XCTAssertEqual(descendant(runtime.root, id: "date.10")?.frame.height, 30)
        XCTAssertEqual(descendant(runtime.root, id: "root")?.style.background, .token("card"))
        XCTAssertFalse(fixture.names.contains("peerMediaPhotos.open"))

        fixture.publish?(snapshot([header("10", "OCTOBER 2026")], transparent: true, dateColor: "#ff0000ff"))
        layout(runtime)
        XCTAssertNotEqual(descendant(runtime.root, id: "root")?.style.background, .token("card"))
        runtime.stopSources()
        XCTAssertTrue(fixture.stopped)
    }

    func testTileSizeComesFromTheLibrary() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(width: 300)
        fixture.publish?(snapshot([line("1", [item("1"), item("2"), item("3")])], tile: 100))
        layout(runtime, width: 300)
        XCTAssertEqual(descendant(runtime.root, id: "2")?.frame.minX, 100)
    }

    func testScrollingPagesHistoryOrSearchResults() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot([line("1", [item("1")])]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertTrue(runtime.handle("scrollTop"))
        fixture.publish?(snapshot([line("1", [item("1")])], searching: true))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertTrue(runtime.handle("scrollTop"))
        fixture.publish?(snapshot([line("1", [item("1")])], external: true))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertTrue(runtime.handle("scrollTop"))
        XCTAssertEqual(fixture.names, ["peerMediaPhotos.page", "peerMediaPhotos.page", "peerMediaPhotos.searchMore"])
        XCTAssertEqual(fixture.calls.prefix(2).map(\.1), [[.string("older")], [.string("newer")]])
    }

    func testTapOpensTheViewer() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot([line("1", [item("1"), item("2", kind: "video", seconds: 12)])]))
        layout(runtime)
        XCTAssertFalse(try XCTUnwrap(descendant(runtime.root, id: "2")).style.tapOnPress)
        try perform(runtime, "2")
        fixture.drainEvents()
        XCTAssertEqual(fixture.names, ["peerMediaPhotos.open"])
        XCTAssertEqual(fixture.calls.last?.1, [.string("2")])
    }

    func testSensitiveMediaGates() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot([line("1", [item("s", native: true, sensitive: true)])]))
        layout(runtime)

        fixture.sensitivity = .record(["enabled": .bool(true), "canAdjust": .bool(true), "needVerification": .bool(true)])
        try perform(runtime, "s")
        fixture.drainEvents()
        XCTAssertEqual(fixture.names, ["peerMediaPhotos.open"])

        fixture.calls.removeAll()
        fixture.sensitivity = .record(["enabled": .bool(false), "canAdjust": .bool(true), "needVerification": .bool(true)])
        try perform(runtime, "s")
        fixture.drainEvents()
        XCTAssertEqual(fixture.names, ["peerMediaPhotos.verifyAge"])

        fixture.calls.removeAll()
        fixture.sensitivity = .record(["enabled": .bool(false), "canAdjust": .bool(true), "needVerification": .bool(false)])
        try perform(runtime, "s")
        fixture.drainEvents()
        XCTAssertEqual(fixture.names, ["ui.confirmOption"])
        XCTAssertEqual(fixture.calls[0].1.map(\.text), ["sensitiveChecked", "Chat.SensitiveContent.Confirm", "Chat.SensitiveContent.Confirm.Ok", "Chat.SensitiveContent.Confirm.Third", "Chat.SensitiveContent", "false"])
        XCTAssertEqual(runtime.value(of: "pending"), .string("s"))
        try XCTUnwrap(fixture.confirmOption)(true)
        fixture.drainEvents()
        fixture.drainEvents()
        XCTAssertEqual(fixture.names, ["ui.confirmOption", "peerMediaPhotos.showSensitive", "peerMediaPhotos.open"])
        XCTAssertEqual(fixture.calls.last?.1, [.string("s")])
        XCTAssertEqual(runtime.value(of: "pending"), .string(""))

        fixture.calls.removeAll()
        try perform(runtime, "s")
        fixture.drainEvents()
        try XCTUnwrap(fixture.confirmOption)(false)
        fixture.drainEvents()
        fixture.drainEvents()
        XCTAssertEqual(fixture.names, ["ui.confirmOption", "peerMediaPhotos.open"])

        fixture.calls.removeAll()
        fixture.sensitivity = .record(["enabled": .bool(false), "canAdjust": .bool(false), "needVerification": .bool(true)])
        try perform(runtime, "s")
        fixture.drainEvents()
        XCTAssertEqual(fixture.names, ["ui.confirm"])
        XCTAssertEqual(fixture.calls[0].1.map(\.text), ["sensitiveAccepted", "Chat.SensitiveContent", "Chat.SensitiveContent.Confirm", "Chat.SensitiveContent.Confirm.Ok"])
        try XCTUnwrap(fixture.confirm)()
        fixture.drainEvents()
        XCTAssertEqual(fixture.names, ["ui.confirm", "peerMediaPhotos.open"])
    }

    func testSelectionPressAndDrag() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot([line("1", [item("1"), item("2")])], selecting: true, selected: ["1"]))
        layout(runtime)
        let tile = try XCTUnwrap(descendant(runtime.root, id: "1"))
        XCTAssertTrue(tile.style.tapOnPress)
        try perform(runtime, "1")
        fixture.drainEvents()
        XCTAssertEqual(runtime.value(of: "paintSelected"), .bool(false))
        let drag = try XCTUnwrap(tile.style.onDrag)
        runtime.perform(action: drag, on: tile, arguments: [.double(100), .double(0), .bool(false)])
        runtime.perform(action: drag, on: tile, arguments: [.double(100), .double(0), .bool(true)])
        try perform(runtime, "2")
        fixture.drainEvents()
        XCTAssertEqual(runtime.value(of: "paintSelected"), .bool(true))
        XCTAssertEqual(fixture.names, ["peerMediaPhotos.select", "peerMediaPhotos.dragSelection", "peerMediaPhotos.select"])
        XCTAssertEqual(fixture.calls.map(\.1), [[.string("1")], [.bool(false)], [.string("2")]])

        fixture.calls.removeAll()
        fixture.publish?(snapshot([line("1", [item("1"), item("2")])]))
        layout(runtime)
        let idle = try XCTUnwrap(descendant(runtime.root, id: "1"))
        runtime.perform(action: try XCTUnwrap(idle.style.onDrag), on: idle, arguments: [.double(100), .double(0), .bool(false)])
        XCTAssertEqual(fixture.names, [])
    }

    func testContextMenuItemsAndActions() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(strings: englishScreenStrings())
        let hls: Value = .record([
            "premium": .bool(true), "originalBytes": .int(12 * 1024 * 1024),
            "variants": .list([.record(["height": .int(720), "standardHeight": .int(720), "bytes": .int(1025)])]),
        ])
        fixture.publish?(snapshot([line("1", [
            item("1"),
            item("2", forward: false, save: "", delete: false),
            item("3", kind: "video", save: "file", qualities: hls),
        ])]))
        layout(runtime)

        try perform(runtime, "1", menu: true)
        fixture.drainEvents()
        XCTAssertEqual(fixture.menu.map(\.title), ["Forward", "Show Message", "Save As...", "", "Delete"])
        XCTAssertEqual(fixture.menu.map(\.icon), ["menu_forward", "menu_show_message", "menu_save_as", nil, "menu_delete"])
        XCTAssertEqual(fixture.menu.map(\.separator), [false, false, false, true, false])
        XCTAssertEqual(fixture.menu.map(\.destructive), [false, false, false, false, true])
        try fixture.pick(0)
        try perform(runtime, "1", menu: true)
        fixture.drainEvents()
        try fixture.pick(1)
        try perform(runtime, "1", menu: true)
        fixture.drainEvents()
        try fixture.pick(2)
        try perform(runtime, "1", menu: true)
        fixture.drainEvents()
        try fixture.pick(4)
        XCTAssertEqual(fixture.names.filter { $0 != "ui.menu" }, ["peerMediaPhotos.forward", "peerMediaPhotos.showMessage", "peerMediaPhotos.save", "peerMediaPhotos.delete"])
        XCTAssertEqual(fixture.calls.filter { $0.0 != "ui.menu" }.map(\.1), [[.string("1")], [.string("1")], [.string("1"), .null], [.string("1")]])

        try perform(runtime, "2", menu: true)
        fixture.drainEvents()
        XCTAssertEqual(fixture.menu.map(\.title), ["Show Message"])

        fixture.calls.removeAll()
        try perform(runtime, "3", menu: true)
        fixture.drainEvents()
        XCTAssertEqual(fixture.menu.map(\.title), ["Forward", "Show Message", "Save Video", "", "Delete"])
        let save = fixture.menu[2]
        XCTAssertEqual(save.icon, "menu_save_as")
        XCTAssertEqual(save.submenu.map(\.title), ["Original (12 MB)", "720p (1.0 KB)"])
        XCTAssertEqual(save.submenu[0].reply, .record(["action": .string("save"), "message": .string("3"), "quality": .int(-1)]))
        try XCTUnwrap(fixture.choose)(save.submenu[1].reply)
        fixture.drainEvents()
        XCTAssertEqual(fixture.calls.last?.0, "peerMediaPhotos.save")
        XCTAssertEqual(fixture.calls.last?.1, [.string("3"), .int(0)])
    }

    func testTileAccessibilityLabelsFollowFileAttributes() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(strings: englishScreenStrings())
        let rows = [
            line("1", [item("photo"), item("unsupported", kind: "unsupported"), item("file", kind: "video", video: false)]),
            line("2", [
                item("video", kind: "video"),
                item("animation", kind: "video", animated: true, video: false),
                item("gif", kind: "gif", native: true),
            ]),
        ]
        for selecting in [false, true] {
            fixture.publish?(snapshot(rows, selecting: selecting, selected: ["gif"]))
            layout(runtime)
            for id in ["photo", "unsupported", "file"] {
                XCTAssertEqual(descendant(runtime.root, id: id)?.style.accessibilityLabel, "Photo", id)
            }
            XCTAssertEqual(descendant(runtime.root, id: "video")?.style.accessibilityLabel, "Video")
            for id in ["animation", "gif"] {
                XCTAssertEqual(descendant(runtime.root, id: id)?.style.accessibilityLabel, "GIF", id)
            }
        }
    }

    func testTileBadgesNativeCellsAndSelection() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot([line("1", [
            item("v", kind: "video", seconds: 65),
            item("l", live: true),
            item("g", kind: "gif", native: true),
            item("u", kind: "unsupported", save: ""),
        ])]))
        layout(runtime)
        XCTAssertEqual(descendant(runtime.root, id: "art.g")?.style.image, "peermedia:g")
        XCTAssertEqual(descendant(runtime.root, id: "art.g")?.style.value, 0)
        XCTAssertEqual(descendant(runtime.root, id: "art.g")?.frame.size, CGSize(width: 87, height: 87))
        XCTAssertNil(descendant(runtime.root, id: "art.u"))
        var texts: [String] = []
        var images: [String] = []
        runtime.root.forEachDescendant { element in
            if !element.style.text.isEmpty { texts.append(element.style.text) }
            if !element.style.image.isEmpty { images.append(element.style.image) }
        }
        XCTAssertTrue(texts.contains("01:05"))
        let pill = try XCTUnwrap(descendant(runtime.root, id: "duration.v"), "the duration pill needs its own layer above the thumbnail")
        XCTAssertEqual(pill.style.text, "01:05")
        XCTAssertEqual(pill.style.zIndex, 1, "a drawn text sits under the thumbnail image layer unless it is raised")
        XCTAssertEqual(pill.frame, CGRect(x: 5, y: 5, width: 47, height: 22))
        XCTAssertTrue(texts.contains("MediaCell.Unsupported"))
        XCTAssertTrue(images.contains("icon.storySearchLivePhoto"))
        XCTAssertFalse(images.contains("icon.chatGroupToggleUnselected"))

        fixture.publish?(snapshot([line("1", [item("v", kind: "video"), item("g", kind: "gif", native: true)])], selecting: true, selected: ["g"]))
        layout(runtime)
        XCTAssertEqual(descendant(runtime.root, id: "art.g")?.style.value, 2)
        var checkboxes = 0
        runtime.root.forEachDescendant { if $0.style.image == "icon.chatGroupToggleUnselected" { checkboxes += 1 } }
        XCTAssertEqual(checkboxes, 1)
    }

    func testSpoilerStillDrawsBlurAndDustThroughSelection() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot([line("1", [item("p")])], transparent: true))
        layout(runtime)
        var ordinary: [NodeKind] = []
        try XCTUnwrap(descendant(runtime.root, id: "p")).forEachDescendant { ordinary.append($0.kind) }

        fixture.publish?(snapshot([line("1", [item("p"), item("s", native: true, spoiler: true), item("g", kind: "gif", native: true)])], transparent: true))
        layout(runtime)
        var kinds: [NodeKind] = []
        try XCTUnwrap(descendant(runtime.root, id: "p")).forEachDescendant { kinds.append($0.kind) }
        XCTAssertEqual(kinds, ordinary)
        XCTAssertEqual(descendant(runtime.root, id: "art.p")?.style.contentMode, "")
        XCTAssertNil(descendant(runtime.root, id: "dust.p"))
        XCTAssertEqual(descendant(runtime.root, id: "art.g")?.style.image, "peermedia:g")
        XCTAssertNil(descendant(runtime.root, id: "dust.g"))

        let art = try XCTUnwrap(descendant(runtime.root, id: "art.s"))
        let dust = try XCTUnwrap(descendant(runtime.root, id: "dust.s"))
        XCTAssertEqual(art.kind, .image)
        XCTAssertEqual(art.style.image, "media:s")
        XCTAssertEqual(art.style.contentMode, "stretch")
        XCTAssertEqual(art.frame.size, CGSize(width: 86, height: 87))
        XCTAssertEqual(dust.kind, .rect)
        guard case let .record(particles) = dust.style.particles else { return XCTFail("the dust needs particles") }
        XCTAssertEqual(particles["style"], .string("spoiler"))
        XCTAssertEqual(particles["revealed"], .bool(false))
        XCTAssertEqual(dust.style.cornerRadius, 4)
        XCTAssertTrue(dust.style.clip)
        XCTAssertEqual(dust.frame, art.frame)
        var media = 0
        try XCTUnwrap(descendant(runtime.root, id: "s")).forEachDescendant { if $0.kind == .media { media += 1 } }
        XCTAssertEqual(media, 0)

        fixture.publish?(snapshot([line("1", [item("p"), item("s", native: true, spoiler: true)])], selecting: true, selected: ["s"], transparent: true))
        layout(runtime)
        XCTAssertTrue(descendant(runtime.root, id: "art.s") === art)
        XCTAssertTrue(descendant(runtime.root, id: "dust.s") === dust)
        var checkboxes = 0
        runtime.root.forEachDescendant { if $0.style.image == "icon.chatGroupToggleUnselected" { checkboxes += 1 } }
        XCTAssertEqual(checkboxes, 2)
        let tile = try XCTUnwrap(descendant(runtime.root, id: "s"))
        var order: [Element] = []
        tile.forEachDescendant { order.append($0) }
        let dustIndex = try XCTUnwrap(order.firstIndex { $0 === dust })
        let circleIndex = try XCTUnwrap(order.firstIndex { $0.style.image == "icon.chatGroupToggleUnselected" })
        XCTAssertGreaterThan(circleIndex, dustIndex)
    }

    func testNonSquareSpoilerStillUsesFullTileDecodeAndInsetClip() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        let photo = item("p", native: true, spoiler: true, fullTileSpoiler: true)
        fixture.publish?(snapshot([line("1", [photo])], transparent: true))
        layout(runtime)

        let underlay = try XCTUnwrap(descendant(runtime.root, id: "spoilerUnderlay.p"))
        let blur = try XCTUnwrap(descendant(runtime.root, id: "art.p"))
        let dust = try XCTUnwrap(descendant(runtime.root, id: "dust.p"))
        let clip = try XCTUnwrap(blur.parent)
        XCTAssertEqual(underlay.style.contentMode, "fill")
        XCTAssertEqual(blur.style.contentMode, "stretch")
        for layer in [underlay, blur] {
            XCTAssertEqual(layer.style.image, "media:p")
            XCTAssertEqual(layer.frame.size, CGSize(width: 87, height: 87))
            XCTAssertEqual(layer.style.scaleX, 86.0 / 87.0, accuracy: 0.00001)
        }
        XCTAssertTrue(dust.parent === clip)
        XCTAssertTrue(clip.style.clip)
        guard case let .record(corners) = clip.style.corners else { return XCTFail("the clip needs continuous corners") }
        XCTAssertEqual(corners["all"]?.asDouble, 4)
        XCTAssertEqual(corners["curve"], .string("continuous"))
        XCTAssertEqual(clip.frame.size, CGSize(width: 86, height: 87))
        XCTAssertEqual(dust.frame.size, clip.frame.size)

        fixture.publish?(snapshot([line("1", [photo])], selecting: true, selected: ["p"], transparent: true))
        layout(runtime)
        XCTAssertTrue(descendant(runtime.root, id: "spoilerUnderlay.p") === underlay)
        XCTAssertTrue(descendant(runtime.root, id: "art.p") === blur)
        XCTAssertTrue(descendant(runtime.root, id: "dust.p") === dust)
        XCTAssertEqual(descendant(runtime.root, id: "p")?.style.accessibilityRole, "checkBox")
    }

    func testEmptyStateOnlyAfterLoading() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        layout(runtime)
        XCTAssertNil(descendant(runtime.root, id: "empty"))
        fixture.publish?(snapshot([], loading: true))
        layout(runtime)
        XCTAssertNil(descendant(runtime.root, id: "empty"))
        fixture.publish?(snapshot([]))
        layout(runtime)
        XCTAssertNotNil(descendant(runtime.root, id: "empty"))
    }
}
