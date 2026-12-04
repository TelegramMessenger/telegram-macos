import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class NotificationCategoryFlowTests: XCTestCase {
    private func document(_ libraries: LoomLibraries, trust: LoomTrust = .app) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.notificationcategory.loom")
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

    private func texts(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let row = elements(runtime, { $0.style.id == id }).first else { return [] }
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(row)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        spin()
    }

    private func spin() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    private func peer(_ id: String, mute: String = "default", until: Int? = nil, tone: String = "default", previews: String = "default", hideSender: String = "default", storyMute: String = "default") -> Value {
        .record(["id": .string(id), "title": .string("P" + id), "mute": .string(mute), "muteUntil": until.map(Value.int) ?? .null,
                 "date": "May 5", "tone": .string(tone), "previews": .string(previews), "hideSender": .string(hideSender), "storyMute": .string(storyMute)])
    }

    private final class Harness {
        var calls: [String] = []
        var menus: [[String]] = []
        var reply: Value = .null
        var settings: [String: Value] = [:]
        var push: ((Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("notifications.category") { [unowned self] _, _, update in
                self.push = update
                update(.record(self.settings))
                return { self.calls.append("cancel") }
            }
            for name in ["toggleCategory", "toggleImportant", "toggleCategoryPreviews", "categorySound", "addException"] {
                libraries.implementAction("notifications." + name) { [unowned self] _, _ in self.calls.append(name) }
            }
            for name in ["editException", "muteException", "muteExceptionUntil", "setExceptionStories", "setExceptionSender", "setExceptionPreviews", "exceptionSound", "removeExceptions"] {
                libraries.implementAction("notifications." + name) { [unowned self] args, _ in
                    self.calls.append(name + " " + args.map { $0.asList.map { "[" + $0.map { $0.text }.joined(separator: ",") + "]" } ?? $0.text }.joined(separator: " "))
                }
            }
            libraries.implementAction("ui.reveal") { [unowned self] args, _ in self.calls.append("reveal " + args[0].text) }
            libraries.implementAction("ui.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + (args[1] == .null ? "nil" : args[1].text))
                call.send(args[0].text, [])
            }
            libraries.implementAction("ui.pickDate") { [unowned self] args, call in
                self.calls.append("pickDate")
                call.send(args[0].text, [.int(1_900_000_000)])
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                func describe(_ item: Value) -> String {
                    guard case let .record(r) = item else { return "" }
                    if r["separator"]?.isTruthy == true { return "-" }
                    let sub = r["items"]?.asList.map { "(" + $0.map(describe).joined(separator: ",") + ")" } ?? ""
                    return (r["id"]?.text ?? r["title"]?.text ?? "") + sub + ":" + (r["icon"]?.text ?? "")
                }
                self.menus.append((args[1].asList ?? []).map(describe))
                if self.reply != .null { call.send(args[0].text, [self.reply]) }
            }
        }
    }

    private func runtime(_ h: Harness, stories: Bool = false, focus: String = "") throws -> LoomRuntime {
        let doc = try Document(data: document(h.libraries).encoded())
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        let runtime = LoomRuntime(document: doc, initialState: ["stories": .bool(stories), "focus": .string(focus)], lazy: false, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func settings(loaded: Bool = true, enabled: Bool = true, storyMute: String = "default", exceptions: [Value] = [], automatic: [Value] = []) -> [String: Value] {
        ["ready": .bool(true), "loaded": .bool(loaded), "enabled": .bool(enabled), "storyMute": .string(storyMute), "displayPreviews": true, "hideSender": "default", "tone": "modern.0", "now": 100, "exceptions": .list(exceptions), "automatic": .list(automatic)]
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try document(LoomTelegramLibraries.registry(), trust: .user))
    }

    func testMessageCategoryRowsStatusesAndActions() throws {
        let h = Harness()
        h.settings = settings(loaded: false)
        let runtime = try runtime(h, focus: "sound")
        XCTAssertEqual(ids(runtime), ["enabled", "previews", "sound", "addException"], "loading shows the spinner row, no Delete All")
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 1)
        XCTAssertTrue(runtime.handle("appear"))
        h.settings = settings(exceptions: [peer("1", mute: "unmuted", tone: "none", previews: "hide"), peer("2", mute: "muted", until: 2147483646), peer("3", mute: "muted", until: 101), peer("4", mute: "muted", until: 100), peer("5", previews: "show")])
        h.push?(.record(h.settings))
        XCTAssertEqual(ids(runtime), ["enabled", "previews", "sound", "addException", "1", "2", "3", "4", "5", "deleteAll"])
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 0)
        XCTAssertEqual(texts(runtime, "1"), ["P1", "NotificationSettings.Exceptions.AlwaysOn, NotificationSettings.Exceptions.CustomSound, NotificationSettings.Exceptions.HidePreview"])
        XCTAssertEqual(texts(runtime, "2").last, "NotificationSettings.Exceptions.AlwaysOff")
        XCTAssertEqual(texts(runtime, "3").last, "NotificationSettings.Exceptions.MutedUntil")
        XCTAssertEqual(texts(runtime, "4").last, "NotificationSettings.Exceptions.AlwaysOn", "an expired mute reads Always On")
        XCTAssertEqual(texts(runtime, "5").last, "NotificationSettings.Exceptions.ShowPreview")
        for id in ["enabled", "previews", "sound", "addException", "3", "deleteAll"] { try tap(runtime, id) }
        XCTAssertTrue(runtime.handle("menu", [.string("enabled")]))
        XCTAssertTrue(h.menus.isEmpty, "rows other than exceptions have no menu")
        XCTAssertTrue(runtime.handle("menu", [.string("1")]))
        XCTAssertTrue(runtime.handle("menu", [.string("3")]))
        XCTAssertEqual(h.menus, [
            ["(mute1h:menu_mute_for_1_hour,mute8h:menu_mute_for_1_hour,mute3d:menu_mute_for_2_days,-,muteUntil:menu_schedule_message,muteForever:menu_mute):menu_mute".replacingOccurrences(of: "(", with: "ChatList.Context.Mute("), "previews:menu_eye", "sound:menu_music", "-", "remove:menu_delete"],
            ["unmute:menu_unmuted", "previews:menu_eye", "sound:menu_music", "-", "remove:menu_delete"],
        ])
        for value in ["unmute", "previews", "sound", "remove", "mute1h", "mute8h", "mute3d", "muteForever", "muteUntil"] {
            XCTAssertTrue(runtime.handle("exceptionMenu", [.string(value)]))
            spin()
        }
        h.reply = .string("previews")
        XCTAssertTrue(runtime.handle("menu", [.string("1")]))
        spin()
        XCTAssertEqual(h.calls, [
            "reveal sound", "toggleCategory", "toggleCategoryPreviews", "categorySound", "addException", "editException 3 false", "confirm nil", "removeExceptions [1,2,3,4,5]",
            "muteException 3 0", "setExceptionPreviews 3 false", "exceptionSound 3", "removeExceptions [3]", "muteException 3 3600", "muteException 3 28800", "muteException 3 259200", "muteException 3 2147483647", "pickDate", "muteExceptionUntil 3 1900000000",
            "setExceptionPreviews 1 true",
        ])
        h.settings = settings(enabled: false)
        h.push?(.record(h.settings))
        XCTAssertEqual(ids(runtime), ["enabled", "addException"], "Options hide while notifications are off and there are no exceptions")
    }

    func testStoriesImportantAutomaticPeersAndMenu() throws {
        let h = Harness()
        h.settings = settings(storyMute: "default", exceptions: [peer("1", storyMute: "muted"), peer("2", hideSender: "hide")], automatic: [peer("2"), peer("9")])
        let runtime = try runtime(h, stories: true)
        XCTAssertEqual(ids(runtime), ["enabled", "important", "previews", "sound", "addException", "1", "2", "9", "deleteAll"], "automatic peers that are not exceptions follow them")
        XCTAssertEqual(texts(runtime, "1").last, "NotificationSettings.Exceptions.AlwaysOff")
        XCTAssertEqual(texts(runtime, "2").last, "NotificationSettings.Exceptions.HideName")
        XCTAssertEqual(texts(runtime, "9").last, "NotificationSettings.Exceptions.Automatic")
        for id in ["enabled", "important", "9"] { try tap(runtime, id) }
        XCTAssertTrue(runtime.handle("menu", [.string("9")]))
        XCTAssertTrue(runtime.handle("menu", [.string("1")]))
        XCTAssertEqual(h.menus, [
            ["storyOn:menu_check_selected", "storyOff:menu_mute", "sender:menu_eye", "sound:menu_music"],
            ["storyOn:menu_unmuted", "storyOff:menu_check_selected", "sender:menu_eye", "sound:menu_music", "-", "remove:menu_delete"],
        ])
        for value in ["storyOn", "storyOff", "sender"] { XCTAssertTrue(runtime.handle("exceptionMenu", [.string(value)])) }
        XCTAssertEqual(h.calls, ["toggleCategory", "toggleImportant", "editException 9 true", "setExceptionStories 1 false", "setExceptionStories 1 true", "setExceptionSender 1 true"])
        h.settings = settings(storyMute: "unmuted", exceptions: [], automatic: [peer("9")])
        h.push?(.record(h.settings))
        XCTAssertEqual(ids(runtime), ["enabled", "previews", "sound", "addException"], "all stories on: no Important row and no automatic peers")
        h.settings = settings(storyMute: "muted")
        h.push?(.record(h.settings))
        XCTAssertEqual(ids(runtime), ["enabled", "important", "addException"])
    }

    func testLegacyEntriesOrderIconsAndL10nKeysAcrossVariants() throws {
        func allTexts(_ runtime: LoomRuntime) -> [String] {
            elements(runtime, { $0.kind == .text }).map(\.style.text)
        }
        func toggleValues(_ runtime: LoomRuntime) -> [Double] {
            elements(runtime, { $0.kind == .toggle }).map(\.style.value)
        }
        func imageNames(_ runtime: LoomRuntime) -> [String] {
            elements(runtime, { $0.kind == .image }).map(\.style.image)
        }

        let h = Harness()
        h.settings = settings(loaded: true, enabled: true)
        let messages = try runtime(h, stories: false)
        XCTAssertEqual(ids(messages), ["enabled", "previews", "sound", "addException"])
        XCTAssertEqual(allTexts(messages), [
            "NotificationSettings.Category.ShowNotifications",
            "NotificationSettings.Options",
            "NotificationSettings.MessagesPreview",
            "NotificationSettings.Category.Sound",
            "NotificationsSound.Note",
            "NotificationSettings.Exceptions.Header",
            "NotificationSettings.Exceptions.Add",
        ])
        XCTAssertEqual(toggleValues(messages), [1, 1])
        XCTAssertEqual(imageNames(messages), ["next", "icon.peerInfoAddMember"])
        XCTAssertEqual(elements(messages, { $0.kind == .text && $0.style.text == "NotificationSettings.Exceptions.Add" }).first?.style.foreground, .token("accent"))

        h.settings = settings(loaded: false, enabled: true)
        h.push?(.record(h.settings))
        XCTAssertEqual(elements(messages, { $0.kind == .spinner }).count, 1)

        h.settings = settings(loaded: true, enabled: false)
        h.push?(.record(h.settings))
        XCTAssertEqual(ids(messages), ["enabled", "addException"])
        XCTAssertEqual(allTexts(messages), [
            "NotificationSettings.Category.ShowNotifications",
            "NotificationSettings.Exceptions.Header",
            "NotificationSettings.Exceptions.Add",
        ])
        XCTAssertEqual(toggleValues(messages), [0])
        XCTAssertEqual(imageNames(messages), ["icon.peerInfoAddMember"])

        let storiesHarness = Harness()
        storiesHarness.settings = settings(loaded: true, storyMute: "default")
        let stories = try runtime(storiesHarness, stories: true)
        XCTAssertEqual(ids(stories), ["enabled", "important", "previews", "sound", "addException"])
        XCTAssertEqual(allTexts(stories), [
            "NotificationSettings.NotifyMeAbout",
            "NotificationSettings.Stories.New",
            "NotificationSettings.Stories.Important",
            "NotificationSettings.Stories.ImportantInfo",
            "NotificationSettings.Options",
            "NotificationSettings.Category.ShowSender",
            "NotificationSettings.Category.Sound",
            "NotificationsSound.Note",
            "NotificationSettings.Exceptions.Header",
            "NotificationSettings.Exceptions.Add",
        ])
        XCTAssertEqual(toggleValues(stories), [0, 1, 1])
        XCTAssertEqual(imageNames(stories), ["next", "icon.peerInfoAddMember"])

        storiesHarness.settings = settings(loaded: true, storyMute: "unmuted")
        storiesHarness.push?(.record(storiesHarness.settings))
        XCTAssertEqual(ids(stories), ["enabled", "previews", "sound", "addException"])
        XCTAssertEqual(allTexts(stories), [
            "NotificationSettings.NotifyMeAbout",
            "NotificationSettings.Stories.New",
            "NotificationSettings.Options",
            "NotificationSettings.Category.ShowSender",
            "NotificationSettings.Category.Sound",
            "NotificationsSound.Note",
            "NotificationSettings.Exceptions.Header",
            "NotificationSettings.Exceptions.Add",
        ])
        XCTAssertEqual(toggleValues(stories), [1, 1])

        storiesHarness.settings = settings(loaded: true, storyMute: "muted")
        storiesHarness.push?(.record(storiesHarness.settings))
        XCTAssertEqual(ids(stories), ["enabled", "important", "addException"])
        XCTAssertEqual(allTexts(stories), [
            "NotificationSettings.NotifyMeAbout",
            "NotificationSettings.Stories.New",
            "NotificationSettings.Stories.Important",
            "NotificationSettings.Stories.ImportantInfo",
            "NotificationSettings.Exceptions.Header",
            "NotificationSettings.Exceptions.Add",
        ])
        XCTAssertEqual(toggleValues(stories), [0, 0])
    }
}
