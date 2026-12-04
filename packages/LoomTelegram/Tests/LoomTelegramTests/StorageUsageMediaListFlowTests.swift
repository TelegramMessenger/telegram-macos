import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class StorageUsageMediaListFlowTests: XCTestCase {
    private final class Fixture {
        var publish: ((Value) -> Void)?
        var publishAudio: ((Value) -> Void)?
        var menu: [LoomMenuItem] = []
        var choose: ((Value) -> Void)?
        var confirm: (() -> Void)?
        var calls: [(String, [Value])] = []
        var stopped = false

        func runtime(tab: String, width: Int = 600) throws -> LoomRuntime {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("DataUsageUI/Sources/DataUsageUI/Loom/storage.medialist.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("storageMedia.items") { [weak self] _, _, publish in
                self?.publish = publish
                return { [weak self] in self?.stopped = true }
            }
            libraries.implementSource("media.audio") { [weak self] _, _, publish in
                self?.publishAudio = publish
                return {}
            }
            for name in ["storageMedia.select", "storageMedia.dragSelection", "storageMedia.preview", "storageMedia.startAudio", "storageMedia.showInChat", "storageMedia.clear", "media.playOrPause", "ui.toast"] {
                libraries.implementAction(name) { [weak self] args, call in
                    self?.calls.append((name, args))
                    if name == "storageMedia.clear" { call.send("cleared", [.string("1 MB")]) }
                }
            }
            libraries.implementAction("ui.menu") { [weak self] args, call in
                self?.menu = LoomMenuItem.parse(args[1])
                self?.choose = { call.send(args[0].text, [$0]) }
            }
            libraries.implementAction("ui.confirm") { [weak self] args, call in
                self?.calls.append(("ui.confirm", args))
                self?.confirm = { call.send(args[0].text, []) }
            }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            let runtime = LoomRuntime(document: document, initialState: ["tab": .string(tab), "width": .int(width)], lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            return runtime
        }

        func pick(_ index: Int) throws {
            let choice = try XCTUnwrap(choose)
            choice(try XCTUnwrap(menu.dropFirst(index).first).reply)
            drainEvents()
        }

        func drainEvents() {
            let delivered = XCTestExpectation(description: "Loom event delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
        }
    }

    private func item(_ id: String, picked: Bool = false, audio: Bool = false, video: Bool = false, spoiler: Bool = false) -> Value {
        .record([
            "id": .string(id), "kind": .string(audio ? (video ? "videoMessage" : "voice") : "file"), "name": audio ? .null : .string("Media \(id)"), "date": .string("11/21/26, 11:00 AM"),
            "size": .string("1 MB"), "art": .string("media:\(id)"), "picked": .bool(picked),
            "audio": .bool(audio), "instantVideo": .bool(audio && video), "playable": .bool(video), "spoiler": .bool(spoiler),
        ])
    }

    private func snapshot(_ items: [Value], editing: Bool = false) -> Value {
        .record(["ready": .bool(true), "editing": .bool(editing), "items": .list(items)])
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
        let row = try XCTUnwrap(descendant(runtime.root, id: id), id)
        let action = try XCTUnwrap(menu ? row.style.onMenu : row.style.onTap, id)
        runtime.perform(action: action, on: row)
    }

    func testFileMenuUsesTheClickedMessageAcrossUpdatesAndConfirmsCacheRemoval() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(tab: "files")
        layout(runtime)
        XCTAssertNil(descendant(runtime.root, id: "file"))
        fixture.publish?(snapshot([item("file"), item("second")]))
        layout(runtime)
        XCTAssertEqual(descendant(runtime.root, id: "file")?.frame.height, 42)
        XCTAssertEqual(descendant(runtime.root, id: "art.file")?.frame.size, CGSize(width: 40, height: 40))
        try perform(runtime, "file")
        XCTAssertEqual(fixture.menu.map(\.icon), ["menu_open_with", "menu_show_message", "menu_select_messages", nil, "menu_delete"])
        XCTAssertEqual(fixture.menu.map(\.separator), [false, false, false, true, false])
        XCTAssertEqual(fixture.menu.map(\.destructive), [false, false, false, false, true])
        fixture.publish?(snapshot([item("second"), item("file")]))
        layout(runtime)
        try fixture.pick(0)
        try perform(runtime, "second", menu: true)
        try fixture.pick(1)
        try perform(runtime, "file", menu: true)
        try fixture.pick(4)
        XCTAssertEqual(fixture.calls.map(\.0), ["storageMedia.preview", "storageMedia.showInChat", "ui.confirm"])
        XCTAssertEqual(fixture.calls[0].1, [.string("file")])
        XCTAssertEqual(fixture.calls[1].1, [.string("second")])
        XCTAssertEqual(runtime.value(of: "pendingClear"), .string("file"))
        try XCTUnwrap(fixture.confirm)()
        fixture.drainEvents()
        fixture.drainEvents()
        XCTAssertEqual(fixture.calls.suffix(2).map(\.0), ["storageMedia.clear", "ui.toast"])
        XCTAssertEqual(fixture.calls.dropLast().last?.1, [.string("file")])
        XCTAssertEqual(runtime.value(of: "pendingClear"), .string(""))
        fixture.publish?(snapshot([item("second")]))
        layout(runtime)
        XCTAssertNil(descendant(runtime.root, id: "file"))
        runtime.stopSources()
        XCTAssertTrue(fixture.stopped)
    }

    func testSelectionMenuEntersEditingAndRowTapToggles() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(tab: "files")
        fixture.publish?(snapshot([item("file")]))
        layout(runtime)
        try perform(runtime, "file", menu: true)
        try fixture.pick(2)
        fixture.publish?(snapshot([item("file", picked: true)], editing: true))
        layout(runtime)
        try perform(runtime, "file")
        fixture.publish?(snapshot([item("file")], editing: true))
        layout(runtime)
        XCTAssertEqual(fixture.calls.map(\.0), ["storageMedia.select", "storageMedia.select"])
        XCTAssertEqual(fixture.calls.map(\.1), [[.string("file"), .string("select")], [.string("file"), .string("toggle")]])
        XCTAssertEqual(runtime.value(of: "data"), snapshot([item("file")], editing: true))
    }

    func testGridAdaptsAndDragSelectionKeepsTheInitialDirection() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(tab: "media", width: 290)
        fixture.publish?(snapshot([item("1", picked: true), item("2", video: true), item("3", spoiler: true), item("4")], editing: true))
        layout(runtime, width: 290)
        let tile = try XCTUnwrap(descendant(runtime.root, id: "1"))
        let drag = try XCTUnwrap(tile.style.onDrag)
        XCTAssertEqual(tile.frame.size, CGSize(width: 97, height: 97))
        XCTAssertEqual(descendant(runtime.root, id: "art.2")?.frame.width, 96)
        XCTAssertEqual(descendant(runtime.root, id: "art.3")?.style.image, "storage-spoiler:3")
        XCTAssertTrue(tile.style.tapOnPress)
        try perform(runtime, "1")
        runtime.perform(action: drag, on: tile, arguments: [.double(100), .double(0), .bool(false)])
        runtime.perform(action: drag, on: tile, arguments: [.double(100), .double(0), .bool(true)])
        XCTAssertEqual(fixture.calls.map(\.0), ["storageMedia.select", "storageMedia.dragSelection"])
        XCTAssertEqual(fixture.calls.last?.1.map(\.asDouble), [3, 97, 0])
        XCTAssertEqual(runtime.value(of: "paintSelected"), .bool(false))
        runtime.set("width", .int(600))
        layout(runtime)
        XCTAssertEqual(descendant(runtime.root, id: "1")?.frame.size, CGSize(width: 150, height: 150))
    }

    func testAudioButtonUsesTheSharedPlayerForTheCurrentTrack() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(tab: "voice")
        fixture.publish?(snapshot([item("voice", audio: true), item("round", audio: true, video: true)]))
        layout(runtime)
        try perform(runtime, "audio.voice")
        XCTAssertEqual(fixture.calls.last?.0, "storageMedia.startAudio")
        let playing = Value.record(["id": .string("voice"), "playing": .bool(true)])
        fixture.publishAudio?(playing)
        layout(runtime)
        XCTAssertEqual(descendant(runtime.root, id: "audio.voice")?.style.image, "icon.storageMusicPause")
        try perform(runtime, "audio.voice")
        XCTAssertEqual(fixture.calls.last?.0, "media.playOrPause")
        XCTAssertTrue(runtime.handle("audioNotQueued", [.string("voice")]))
        XCTAssertEqual(fixture.calls.last?.0, "storageMedia.startAudio")
        try perform(runtime, "round", menu: true)
        try fixture.pick(0)
        XCTAssertEqual(fixture.calls.last?.1, [.string("round")])
        XCTAssertEqual(runtime.value(of: "audio"), playing)
    }
}
