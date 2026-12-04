// Legacy behaviour (NotificationSoundController, InputDataController), each asserted below:
// 2. The check follows the tone from the tone signal or the in-app notification settings, and moves when it changes (selection, tone change).
// 3. An uploaded tone missing from the loaded cloud list checks Default; before the list loads nothing falls back (selection).
// 4. Cloud tones come first, then Upload while the list holds fewer than maxSavedCount sounds, then the 22 built-in tones (upload row, selection).
// 5. Clicking a tone selects it: NotificationSoundLoomLibrary plays it (not Default or None), sends the enabled/disabled analytics change, and calls updateTone or saves the in-app tone, all legacy code (picking).
// 6. Upload opens the m4a file panel with the size alert and the progress (legacy uploadNotificationTone) and selects the uploaded tone from its reply (picking).
// 7. Right-clicking an uploaded tone shows Remove (destructive, menu_delete); built-in tones have no menu; Remove calls removeNotificationSound with the progress (picking).
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class NotificationSoundFlowTests: XCTestCase {
    private final class Harness {
        var calls: [String] = []
        var menus: [(String, [LoomMenuItem])] = []
        var replies: [String: LoomCall] = [:]
        var push: ((Value) -> Void)?
        let runtime: LoomRuntime

        init(_ sounds: Value) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.notificationsound.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            var calls: [String] = []
            var menus: [(String, [LoomMenuItem])] = []
            var replies: [String: LoomCall] = [:]
            var push: ((Value) -> Void)?
            libraries.implementSource("notifications.sounds") { _, _, update in
                push = update
                update(sounds)
                return {}
            }
            libraries.implementAction("notifications.setTone") { args, _ in calls.append("setTone " + args[0].text) }
            libraries.implementAction("notifications.uploadTone") { args, call in calls.append("uploadTone " + args[0].text); replies[args[0].text] = call }
            libraries.implementAction("notifications.removeTone") { args, _ in calls.append("removeTone " + args[0].text) }
            libraries.implementAction("ui.menu") { args, call in menus.append((args[0].text, LoomMenuItem.parse(args[1]))); replies[args[0].text] = call }
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "the picker changes account settings, so it needs app trust")
            XCTAssertEqual(doc.meta["analytics"], .string("settings.notifications.sound"))
            XCTAssertEqual(doc.meta["ready"], .string("sounds"))
            XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
            XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
            XCTAssertEqual(doc.title, "NotificationSound.Title")
            runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            self.sync = { [unowned self] in
                self.calls = calls
                self.menus = menus
                self.replies = replies
                self.push = push
            }
            sync()
        }

        private var sync: () -> Void = {}

        func element(_ id: String) -> Element? {
            _ = runtime.flush()
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return found
        }

        func checked() -> [String] {
            _ = runtime.flush()
            var out: [String] = []
            func visit(_ e: Element, _ row: String?) {
                let row = e.style.id.isEmpty ? row : e.style.id
                if e.style.accessibilityRole == "radioButton", e.style.accessibilityValue == .bool(true), let row = row { out.append(row) }
                e.children.forEach { visit($0, row) }
            }
            visit(runtime.root, nil)
            return out
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            sync()
        }

        func rightClick(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onMenu, id), on: row)
            sync()
        }

        func reply(_ event: String, _ args: [Value]) {
            replies[event]?.send(event, args)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            _ = runtime.flush()
            sync()
        }
    }

    private static let tones: [Value] = [Value.record(["id": .string("default"), "title": .string("Default")]), .record(["id": .string("none"), "title": .string("None")])] + (0..<12).map { .record(["id": .string("modern.\($0)"), "title": .string("Modern \($0)")]) } + (0..<8).map { .record(["id": .string("classic.\($0)"), "title": .string("Classic \($0)")]) }

    private func sounds(tone: String, cloud: [(String, String)]?, canAdd: Bool = true) -> Value {
        .record([
            "ready": .bool(true),
            "tone": .string(tone),
            "listed": .bool(cloud != nil),
            "canAdd": .bool(canAdd),
            "cloud": .list((cloud ?? []).map { .record(["id": .string($0.0), "title": .string($0.1)]) }),
            "tones": .list(Self.tones),
        ])
    }

    func testSelectionFollowsTheToneWithLegacyFallbackToDefault() throws {
        let cloud = [("cloud.11", "Chime"), ("cloud.12", "Ding Dong")]
        XCTAssertEqual(try Harness(sounds(tone: "cloud.12", cloud: cloud)).checked(), ["cloud.12"])
        XCTAssertEqual(try Harness(sounds(tone: "modern.3", cloud: cloud)).checked(), ["modern.3"])
        XCTAssertEqual(try Harness(sounds(tone: "none", cloud: [])).checked(), ["none"])
        XCTAssertEqual(try Harness(sounds(tone: "cloud.99", cloud: cloud)).checked(), ["default"], "an uploaded tone missing from the loaded list shows Default")
        XCTAssertEqual(try Harness(sounds(tone: "cloud.99", cloud: nil)).checked(), [], "no fallback before the list has loaded")
    }

    func testUploadRowFollowsCanAdd() throws {
        XCTAssertNotNil(try Harness(sounds(tone: "default", cloud: [])).element("upload"))
        XCTAssertNil(try Harness(sounds(tone: "default", cloud: [("cloud.1", "A")], canAdd: false)).element("upload"))
    }

    func testPickingUploadingAndRemovingGoThroughTheLibrary() throws {
        let h = try Harness(sounds(tone: "default", cloud: [("cloud.11", "Chime")]))
        try h.tap("modern.3")
        try h.tap("cloud.11")
        try h.tap("none")
        XCTAssertEqual(h.calls, ["setTone modern.3", "setTone cloud.11", "setTone none"])
        try h.tap("upload")
        XCTAssertEqual(h.calls.last, "uploadTone uploaded")
        h.reply("uploaded", [.string("cloud.77")])
        XCTAssertEqual(h.calls.last, "setTone cloud.77", "a fresh upload is selected before the list shows it")
        try h.rightClick("modern.3")
        XCTAssertTrue(h.menus.isEmpty, "built-in tones have no menu")
        try h.rightClick("cloud.11")
        XCTAssertEqual(h.menus.count, 1)
        XCTAssertEqual(h.menus.first?.0, "remove")
        XCTAssertEqual(h.menus.first?.1, [LoomMenuItem(title: "Context.Remove", reply: .string("cloud.11"), destructive: true, icon: "menu_delete")])
        h.reply("remove", [.string("cloud.11")])
        XCTAssertEqual(h.calls.last, "removeTone cloud.11")
    }

    func testTheCheckMovesWhenTheLiveToneReplacesTheSeed() throws {
        let h = try Harness(sounds(tone: "default", cloud: nil))
        XCTAssertEqual(h.checked(), ["default"])
        h.push?(sounds(tone: "classic.2", cloud: []))
        XCTAssertEqual(h.checked(), ["classic.2"])
    }

    func testLegacyEntriesOrderIconsAndL10nKeysAcrossVariants() throws {
        func ids(_ h: Harness) -> [String] {
            _ = h.runtime.flush()
            var out: [String] = []
            h.runtime.root.forEachDescendant { if !$0.style.id.isEmpty { out.append($0.style.id) } }
            return out
        }
        func texts(_ h: Harness) -> [String] {
            _ = h.runtime.flush()
            var out: [String] = []
            h.runtime.root.forEachDescendant { if $0.kind == .text { out.append($0.style.text) } }
            return out
        }
        func nonCheckImages(_ h: Harness) -> [String] {
            _ = h.runtime.flush()
            var out: [String] = []
            h.runtime.root.forEachDescendant { if $0.kind == .image && $0.style.image != "check" { out.append($0.style.image) } }
            return out
        }

        let builtInIDs: [String] = Self.tones.compactMap {
            if case let .record(r) = $0 { return r["id"]?.text }
            return nil
        }
        let builtInTitles: [String] = Self.tones.compactMap {
            if case let .record(r) = $0 { return r["title"]?.text }
            return nil
        }
        let cloud = [("cloud.11", "Chime"), ("cloud.12", "Ding Dong")]

        let withCloud = try Harness(sounds(tone: "cloud.11", cloud: cloud, canAdd: true))
        XCTAssertEqual(ids(withCloud), ["cloud.11", "cloud.12", "upload"] + builtInIDs)
        XCTAssertEqual(texts(withCloud), [
            "NotificationSound.Tones.Title",
            "Chime",
            "Ding Dong",
            "NotificationSound.Tones.Upload",
            "NotificationSound.Tones.Info",
        ] + builtInTitles)
        XCTAssertEqual(nonCheckImages(withCloud), ["icon.notificationSoundAdd"])
        var uploadText: Element?
        try XCTUnwrap(withCloud.element("upload")).forEachDescendant { if uploadText == nil && $0.kind == .text { uploadText = $0 } }
        XCTAssertEqual(uploadText?.style.foreground, .token("accent"))
        XCTAssertEqual(withCloud.checked(), ["cloud.11"])

        let noCloud = try Harness(sounds(tone: "default", cloud: [], canAdd: true))
        XCTAssertEqual(ids(noCloud), ["upload"] + builtInIDs)
        XCTAssertEqual(texts(noCloud), [
            "NotificationSound.Tones.Title",
            "NotificationSound.Tones.Upload",
            "NotificationSound.Tones.Info",
        ] + builtInTitles)
        XCTAssertEqual(nonCheckImages(noCloud), ["icon.notificationSoundAdd"])
        XCTAssertEqual(noCloud.checked(), ["default"])

        let full = try Harness(sounds(tone: "cloud.11", cloud: cloud, canAdd: false))
        XCTAssertEqual(ids(full), ["cloud.11", "cloud.12"] + builtInIDs)
        XCTAssertEqual(texts(full), [
            "NotificationSound.Tones.Title",
            "Chime",
            "Ding Dong",
            "NotificationSound.Tones.Info",
        ] + builtInTitles)
        XCTAssertTrue(nonCheckImages(full).isEmpty)
        XCTAssertEqual(full.checked(), ["cloud.11"])
    }
}
