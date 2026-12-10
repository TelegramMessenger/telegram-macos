import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class NotificationExceptionFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "nothing shows until the settings arrive",
        "Always On / Always Off (updateMute), previews on/off (updatePreviews), the tone list (updateSound) stay pending until Done; Done without changes saves nothing",
        "a new exception starts flipped from the default",
        "stories exceptions hide the tones while off and follow Automatic",
        "the tones: none, default, classic, modern and uploaded cloud tones; Upload (upload), removing a cloud tone (removeCloudSound), a missing cloud tone falls back",
        "with no uploaded tones and no room left only the texts show",
        "Remove exception (remove) removes it and closes",
    ]

    private func document(_ libraries: LoomLibraries, trust: LoomTrust = .app) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.notificationexception.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        return try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: trust,
                                        modules: LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent()))
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func checked(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).filter { row in
            var on = false
            func visit(_ e: Element) { if e.kind == .image && e.style.image == "check" && !e.style.hidden { on = true }; e.children.forEach(visit) }
            visit(row)
            return on
        }.map { $0.style.id }
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { $0.kind == .text }).map { $0.style.text }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    private static let modern = ["default", "none"] + (0..<12).map { "modern.\($0)" }
    private static let classic = (0..<8).map { "classic.\($0)" }

    private func settings(mute: String = "default", enabled: Bool = true, categoryStoryMute: String = "unmuted", previews: String = "default", displayPreviews: Bool = true, sound: String = "default", maxSaved: Int = 3, cloud: [String]? = ["cloud.7", "cloud.8"]) -> Value {
        let files = cloud?.map { id in
            Value.record(["id": .string(id), "fileName": .string(id + ".m4a"), "stem": .string(id), "voice": false])
        }
        return .record(["ready": true, "now": 100, "mute": .string(mute), "muteUntil": 101, "storyMute": .string(mute),
                        "enabled": .bool(enabled), "categoryStoryMute": .string(categoryStoryMute), "displayPreviews": .string(previews),
                        "hideSender": .string(previews), "categoryDisplayPreviews": .bool(displayPreviews), "categoryHideSender": "default",
                        "tone": .string(sound), "categoryTone": "default", "appTone": "modern.0", "maxSaved": .int(maxSaved),
                        "cloud": files.map(Value.list) ?? .null])
    }

    private final class Harness {
        var calls: [String] = []
        var menus: [[String]] = []
        var menuReply: Value = .null
        var uploadReply = "cloud.9"
        var settings: Value = .null
        var push: ((Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("notifications.exception") { [unowned self] _, _, update in
                self.push = update
                if self.settings != .null { update(self.settings) }
                return { self.calls.append("cancel") }
            }
            for name in ["playTone", "removeTone", "saveException", "removeExceptions"] {
                libraries.implementAction("notifications." + name) { [unowned self] args, _ in
                    self.calls.append(name + " " + args.map { $0.asList.map { "[" + $0.map { $0.text }.joined(separator: ",") + "]" } ?? "'" + $0.text + "'" }.joined(separator: " "))
                }
            }
            libraries.implementAction("notifications.uploadTone") { [unowned self] args, call in
                self.calls.append("uploadTone " + args[0].text)
                call.send(args[0].text, [.string(self.uploadReply)])
            }
            libraries.implementAction("ui.done") { [unowned self] _, _ in self.calls.append("done") }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                self.menus.append((args[1].asList ?? []).map { item in
                    guard case let .record(r) = item else { return "" }
                    return [r["title"]?.text ?? "", r["id"]?.text ?? "", r["destructive"]?.isTruthy == true ? "destructive" : "", r["icon"]?.text ?? ""].joined(separator: ":")
                })
                if self.menuReply != .null { call.send(args[0].text, [self.menuReply]) }
            }
        }
    }

    private func runtime(_ h: Harness, stories: Bool = false, isNew: Bool = false, automatic: Bool = false) throws -> LoomRuntime {
        let doc = try Document(data: document(h.libraries).encoded())
        let runtime = LoomRuntime(document: doc, initialState: ["peer": .string("42"), "stories": .bool(stories), "isNew": .bool(isNew), "automatic": .bool(automatic)], lazy: false, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try document(LoomTelegramLibraries.registry(), trust: .user))
    }

    func testNothingShowsUntilTheSettingsArrive() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), [])
        h.settings = settings()
        h.push?(h.settings)
        XCTAssertEqual(ids(runtime), ["remove", "alwaysOn", "alwaysOff", "previewOn", "previewOff", "cloud.7", "cloud.8", "upload"] + Self.modern + Self.classic)
    }

    func testExistingMessageExceptionPicksStayPendingUntilDone() throws {
        let h = Harness()
        h.settings = settings(mute: "muted", previews: "hide", sound: "modern.3")
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["remove", "alwaysOn", "alwaysOff", "cloud.7", "cloud.8", "upload"] + Self.modern + Self.classic, "a muted chat hides the preview section but keeps the tones")
        XCTAssertEqual(checked(runtime), ["alwaysOff", "modern.3"])
        XCTAssertTrue(texts(runtime).contains("NotificationSettings.Exception.NotificationsHeader"))
        try tap(runtime, "alwaysOn")
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOff", "modern.3"])
        XCTAssertTrue(texts(runtime).contains("NotificationSettings.Exception.PreviewHeader"))
        try tap(runtime, "previewOn")
        try tap(runtime, "classic.2")
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOn", "classic.2"])
        XCTAssertEqual(h.calls, ["playTone 'classic.2'"], "nothing is saved before Done")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(h.calls, ["playTone 'classic.2'", "saveException 'on' 'on' 'classic.2'", "done"])
    }

    func testReturnUsesTheDoneActionForMessageAndStoryExceptions() throws {
        for stories in [false, true] {
            let h = Harness()
            h.settings = settings(mute: "muted", previews: "hide", sound: "modern.3")
            let runtime = try runtime(h, stories: stories)
            XCTAssertEqual(runtime.document.meta["returnKey"], .string("primary"))
            try tap(runtime, "alwaysOn")
            try tap(runtime, "previewOn")
            try tap(runtime, "classic.2")
            XCTAssertEqual(h.calls, ["playTone 'classic.2'"])
            let action = try XCTUnwrap(runtime.document.meta["returnKey"]?.asString)
            XCTAssertTrue(runtime.handle(action))
            XCTAssertEqual(h.calls, ["playTone 'classic.2'", "saveException 'on' 'on' 'classic.2'", "done"])
        }
    }

    func testDoneWithoutChangesSavesNothingAndRemoveCloses() throws {
        let h = Harness()
        h.settings = settings(mute: "unmuted")
        let runtime = try runtime(h)
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOn", "default"], "previews follow the category, the chat's own sound is Default")
        XCTAssertTrue(runtime.handle("primary"))
        try tap(runtime, "remove")
        XCTAssertEqual(h.calls, ["saveException '' '' ''", "done", "removeExceptions [42]", "done"])
    }

    func testNewExceptionStartsFlippedFromTheDefault() throws {
        let h = Harness()
        h.settings = settings(displayPreviews: false)
        let runtime = try runtime(h, isNew: true)
        XCTAssertFalse(ids(runtime).contains("remove"), "a new exception can't be removed")
        XCTAssertEqual(checked(runtime), ["alwaysOff", "default"], "the category notifies, so a new exception starts muted")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(h.calls, ["saveException 'off' '' ''", "done"], "Done writes the flipped mute without a tap")

        let own = Harness()
        own.settings = settings(mute: "unmuted", enabled: false)
        let kept = try self.runtime(own, isNew: true)
        XCTAssertEqual(checked(kept), ["alwaysOn", "previewOn", "default"], "a chat with its own mute keeps it")
        XCTAssertTrue(kept.handle("primary"))
        XCTAssertEqual(own.calls, ["saveException '' '' ''", "done"])
    }

    func testStoriesHideTonesWhenOffAndFollowAutomatic() throws {
        let h = Harness()
        h.settings = settings(categoryStoryMute: "default")
        let runtime = try runtime(h, stories: true)
        XCTAssertEqual(ids(runtime), ["remove", "alwaysOn", "alwaysOff"], "stories off end after the mute card")
        XCTAssertTrue(texts(runtime).contains("NotificationSettings.Exception.StoriesHeader"))
        try tap(runtime, "alwaysOn")
        XCTAssertEqual(ids(runtime), ["remove", "alwaysOn", "alwaysOff", "previewOn", "previewOff", "cloud.7", "cloud.8", "upload"] + Self.modern + Self.classic)
        XCTAssertTrue(texts(runtime).contains("NotificationSettings.Exception.AuthorNameHeader"))

        let auto = Harness()
        auto.settings = settings(categoryStoryMute: "default", previews: "hide")
        let automatic = try self.runtime(auto, stories: true, automatic: true)
        XCTAssertEqual(checked(automatic), ["alwaysOn", "previewOff", "default"], "an automatic peer is on by default and can't be removed")
        XCTAssertTrue(automatic.handle("primary"))
        XCTAssertEqual(auto.calls, ["saveException '' '' ''", "done"])
    }

    func testMutedStoriesEndsAtTheFinalSectionGap() throws {
        let harness = Harness()
        harness.settings = settings(mute: "muted")
        let runtime = try runtime(harness, stories: true)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 340, height: 760))
        let scroll = try XCTUnwrap(elements(runtime, { $0.kind == .scroll }).first)
        let finalRow = try XCTUnwrap(elements(runtime, { $0.style.id == "alwaysOff" }).first)
        var finalRowBottom = finalRow.frame.maxY
        var parent = finalRow.parent
        while let element = parent, element !== scroll {
            finalRowBottom += element.frame.minY
            parent = element.parent
        }
        XCTAssertEqual(scroll.contentSize.height - finalRowBottom, 21)
    }

    func testTonesMenuUploadAndMissingCloudSound() throws {
        let h = Harness()
        h.settings = settings(sound: "cloud.5")
        let runtime = try runtime(h)
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOn", "default"], "a cloud sound missing from the list checks Default")
        XCTAssertTrue(runtime.handle("menu", [.string("alwaysOn")]))
        XCTAssertTrue(runtime.handle("menu", [.string("modern.1")]))
        XCTAssertTrue(h.menus.isEmpty, "only uploaded tones have a menu")
        h.menuReply = .string("remove")
        XCTAssertTrue(runtime.handle("menu", [.string("cloud.8")]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(h.menus, [["Context.Remove:remove:destructive:menu_delete"]])
        try tap(runtime, "upload")
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOn", "default"], "the uploaded tone is checked once the list has it")
        h.settings = settings(sound: "cloud.5", maxSaved: 2, cloud: ["cloud.7", "cloud.9"])
        h.push?(h.settings)
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOn", "cloud.9"])
        XCTAssertFalse(ids(runtime).contains("upload"), "Upload hides at the saved tones limit")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(h.calls, ["removeTone 'cloud.8'", "uploadTone uploaded", "playTone 'cloud.9'", "saveException '' '' 'cloud.9'", "done"])
    }

    func testCloudToneDoesNotFallBackUntilTheSoundListLoads() throws {
        let harness = Harness()
        harness.settings = settings(sound: "cloud.5", cloud: nil)
        let runtime = try runtime(harness)
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOn"])

        harness.push?(settings(sound: "cloud.5", cloud: []))
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOn", "default"])

        harness.push?(settings(sound: "cloud.5", cloud: ["cloud.5"]))
        XCTAssertEqual(checked(runtime), ["alwaysOn", "previewOn", "cloud.5"])
    }

    func testNoUploadedTonesAndNoRoomLeavesOnlyTheTexts() throws {
        let h = Harness()
        h.settings = settings(maxSaved: 0, cloud: [])
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["remove", "alwaysOn", "alwaysOff", "previewOn", "previewOff"] + Self.modern + Self.classic)
        XCTAssertTrue(texts(runtime).contains("NotificationSound.Tones.Info"))
    }
}
