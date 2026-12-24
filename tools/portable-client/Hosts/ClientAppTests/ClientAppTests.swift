@testable import ClientApp
import ClientPlatform
import Foundation
import ImageDecodeIsolated
import LoomCompiler
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

#if os(Windows)
import ucrt
private func duplicate(_ descriptor: Int32) -> Int32 { _dup(descriptor) }
private func restore(_ source: Int32, _ target: Int32) { _ = _dup2(source, target) }
private func shut(_ descriptor: Int32) { _ = _close(descriptor) }
#else
private func duplicate(_ descriptor: Int32) -> Int32 { dup(descriptor) }
private func restore(_ source: Int32, _ target: Int32) { _ = dup2(source, target) }
private func shut(_ descriptor: Int32) { _ = close(descriptor) }
#endif

final class ClientAppTests: XCTestCase {
    private func labels() throws -> ClientLabels {
        try SamplePeers.labels()
    }

    private func withoutErrorOutput(_ body: () -> Void) {
        fflush(nil)
        let kept = duplicate(2)
        shut(2)
        body()
        restore(kept, 2)
        shut(kept)
    }

    private static let documents = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/fixtures").standardized

    private func sample() throws -> ClientApp {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = try ClientApp(ClientOptions(["--root", root.path, "--documents", Self.documents.path, "--sample"])), manager = app.session.manager
        addTeardownBlock {
            let opened = DispatchGroup()
            opened.enter()
            _ = manager.transaction { _ in }.start(completed: { opened.leave() })
            for box in [manager.mediaBox.storageBox, manager.mediaBox.cacheStorageBox] {
                opened.enter()
                _ = (box.totalSize() |> take(1)).start(completed: { opened.leave() })
            }
            _ = opened.wait(timeout: .now() + 10)
            try? FileManager.default.removeItem(at: root)
        }
        return app
    }

    private static let size = CGSize(width: 900, height: 640)

    private static let chat: [String: Value] = ["stage": "main", "chat": ["title": "Ada Park", "status": "", "typing": "", "writable": true, "muted": false]]

    func testShiftEnterStartsANewLineAndEnterSends() throws {
        let window = try sample().screen("client.window", state: Self.chat, libraries: { _ in })
        var sent: [String] = []
        window.emitted = { name, arguments in
            if name == "send" { sent.append(arguments.first?.asString ?? "") }
            return true
        }
        window.frame(Self.size, scale: 1, time: 0)
        XCTAssertTrue(window.focus(on: "draft"))
        window.type("one")
        window.key("enter", modifiers: 1)
        window.type("two")
        XCTAssertEqual(sent, [])
        XCTAssertEqual(window.value("draft").asString, "one\ntwo")
        window.frame(Self.size, scale: 1, time: 0.1)
        window.key("enter", modifiers: 0)
        XCTAssertEqual(sent, ["one\ntwo"])
        XCTAssertEqual(window.value("draft").asString, "")
    }

    private func press(_ name: String, _ window: Screen, at time: Double) throws {
        Desktop.screen = window
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name))), 0)
        window.frame(Self.size, scale: 1, time: time)
    }

    func testEscapeClosesTheTopmostThing() throws {
        let app = try sample(), window = try XCTUnwrap(app.window)
        defer { Desktop.screen = nil }
        app.show(Self.chat.merging(["searching": true, "quote": ["title": "Ada Park", "text": "Hi", "icon": ""]]) { $1 })
        var answer = "", picked = false
        app.ask(ClientDialog(text: "Delete?")) { answer = $0 }
        app.choose([["id": "pin", "title": "Pin"]]) { _ in picked = true }
        window.frame(Self.size, scale: 1, time: 0)

        try press("escape", window, at: 1)
        XCTAssertEqual(answer, "cancel")
        XCTAssertEqual(window.value("dialog"), .null)
        XCTAssertNotEqual(window.value("menu"), .null)
        try press("escape", window, at: 2)
        XCTAssertEqual(window.value("menu"), .null)
        XCTAssertFalse(picked)
        XCTAssertTrue(window.value("searching").isTruthy)

        XCTAssertTrue(window.focus(on: "search"))
        window.type("ada")
        window.frame(Self.size, scale: 1, time: 3)
        try press("escape", window, at: 4)
        XCTAssertFalse(window.value("searching").isTruthy)
        XCTAssertEqual(window.value("search").asString, "")
        XCTAssertNotEqual(window.value("quote"), .null)
        window.type("lost")
        XCTAssertEqual(window.value("search").asString, "")
    }

    private func click(_ place: CGPoint, _ window: Screen, at time: Double, during: () -> Void = {}, after: () -> Void = {}) {
        window.down(place, button: 0, clicks: 1, modifiers: 0)
        window.frame(Self.size, scale: 1, time: time)
        during()
        window.up(place, button: 0, clicks: 1, modifiers: 0)
        after()
        window.frame(Self.size, scale: 1, time: time + 0.1)
        window.frame(Self.size, scale: 1, time: time + 0.2)
    }

    private func place(_ id: String, in column: Screen) -> CGPoint? {
        stride(from: 4, to: 640, by: 4).lazy.map { CGPoint(x: 150, y: $0) }.first { column.hit($0) { $0.style.id == id } != nil }
    }

    private func embed(_ source: String, _ name: String, _ app: ClientApp) throws -> Screen {
        let screen = try Screen(document: try LoomCompiler.compile(source), title: "", size: Self.size, state: [:])
        app.place(screen, name)
        return screen
    }

    func testTypingGoesToTheMessageAfterAClickInTheChat() throws {
        let app = try sample(), window = try XCTUnwrap(app.window), place = CGPoint(x: 600, y: 300)
        app.show(Self.chat)
        window.frame(Self.size, scale: 1, time: 0)
        for time in [1.0, 2.0] {
            click(place, window, at: time)
            window.type("a")
        }
        XCTAssertEqual(window.value("draft").asString, "aa")
    }

    func testMenusAndDialogsKeepTheKeysFromTheMessage() throws {
        let app = try sample(), window = try XCTUnwrap(app.window), place = CGPoint(x: 600, y: 300)
        let handle = window.emitted
        var sent = 0
        window.emitted = { name, arguments in
            if name == "send" { sent += 1 }
            return handle?(name, arguments) ?? false
        }
        app.show(Self.chat)
        window.frame(Self.size, scale: 1, time: 0)
        window.type("half")
        for (time, cover) in [(1.0, { app.choose([["id": "pin", "title": "Pin"]]) { _ in } }), (2.0, { app.ask(ClientDialog(text: "Open?")) { _ in } })] {
            click(place, window, at: time, during: cover)
            XCTAssertFalse(window.editing)
            window.type("x")
            window.key("enter", modifiers: 0)
            window.frame(Self.size, scale: 1, time: time + 0.3)
            XCTAssertEqual(window.value("draft").asString, "half")
            _ = window.send("escape")
            window.frame(Self.size, scale: 1, time: time + 0.4)
            window.frame(Self.size, scale: 1, time: time + 0.5)
            XCTAssertTrue(window.editing)
        }
        XCTAssertEqual(sent, 0)
    }

    func testAFieldInsideAPageKeepsItsFocusWhileAChatIsOpen() throws {
        let app = try sample(), window = try XCTUnwrap(app.window)
        let settings = try embed("state text = \"\"\nVStack { TextField(\"Find\", text: $text).frame(height: 32).fillWidth().id(\"find\") }.padding(top: 60)", "settings", app)
        app.show(Self.chat.merging(["settings": true]) { $1 })
        window.frame(Self.size, scale: 1, time: 0)
        click(try XCTUnwrap(place("find", in: settings)), window, at: 1)
        window.type("privacy")
        XCTAssertEqual(settings.value("text").asString, "privacy")
        XCTAssertEqual(window.value("draft").asString, "")
    }

    func testEscapeInTheSettingsSearchLeavesTheEditedMessageAlone() throws {
        let app = try sample(), window = try XCTUnwrap(app.window)
        defer { Desktop.screen = nil }
        let settings = try embed("state query = \"\"\nVStack { TextField(\"Find\", text: $query).frame(height: 32).fillWidth().id(\"find\") }.padding(top: 60)", "settings", app)
        let quote: Value = ["title": "Edit Message", "text": "Hi", "icon": ""]
        app.show(Self.chat.merging(["settings": true, "quote": quote, "draft": "changed"]) { $1 })
        window.frame(Self.size, scale: 1, time: 0)
        click(try XCTUnwrap(place("find", in: settings)), window, at: 1)
        window.type("priv")
        try press("escape", window, at: 2)
        window.frame(Self.size, scale: 1, time: 3)
        XCTAssertEqual(settings.value("query").asString, "")
        XCTAssertFalse(settings.editing)
        XCTAssertEqual(window.value("quote"), quote)
        window.type("!")
        XCTAssertEqual(window.value("draft").asString, "changed!")
    }

    func testTheSearchGetsTheFocusBackWhenTheChatTakesNoMessages() throws {
        let app = try sample(), window = try XCTUnwrap(app.window)
        _ = try embed("Text(\"Result\")", "search", app)
        app.show(["stage": "main", "searching": true, "chat": ["title": "News", "status": "", "typing": "", "writable": false, "muted": false]])
        app.focus("draft")
        window.frame(Self.size, scale: 1, time: 0)
        click(CGPoint(x: 100, y: 400), window, at: 1)
        window.type("a")
        XCTAssertEqual(window.value("search").asString, "a")
    }

    func testAClickInTheResultsKeepsTheSearchField() throws {
        let app = try sample(), window = try XCTUnwrap(app.window)
        _ = try embed("Text(\"Result\")", "search", app)
        app.show(Self.chat.merging(["searching": true]) { $1 })
        window.frame(Self.size, scale: 1, time: 0)
        click(CGPoint(x: 100, y: 400), window, at: 1)
        window.type("a")
        XCTAssertEqual(window.value("search").asString, "a")
        click(CGPoint(x: 600, y: 300), window, at: 2)
        window.type("b")
        XCTAssertEqual(window.value("draft").asString, "b")
        XCTAssertTrue(window.focus(on: "search"))
        try press("escape", window, at: 3)
        window.frame(Self.size, scale: 1, time: 4)
        window.type("c")
        XCTAssertEqual(window.value("draft").asString, "bc")
    }

    func testTheArrowGivesTheKeyboardBackAndAClickOpensTheSearchAgain() throws {
        for (state, draft) in [(Self.chat, "bc"), (["stage": "main"], "")] {
            let app = try sample(), window = try XCTUnwrap(app.window), field = CGPoint(x: 150, y: 25)
            _ = try embed("Text(\"Result\")", "search", app)
            app.show(state)
            window.frame(Self.size, scale: 1, time: 0)
            click(field, window, at: 1)
            window.type("a")
            XCTAssertEqual(window.value("search").asString, "a")
            click(CGPoint(x: 26, y: 25), window, at: 2, after: { window.type("b") })
            XCTAssertFalse(window.value("searching").isTruthy)
            window.type("c")
            XCTAssertEqual(window.value("search").asString, "")
            XCTAssertEqual(window.value("draft").asString, draft)
            click(field, window, at: 3)
            XCTAssertTrue(window.value("searching").isTruthy)
        }
    }

    func testEscapeWhileTheArrowIsPressedGivesTheKeyboardBackToo() throws {
        let app = try sample(), window = try XCTUnwrap(app.window)
        app.show(Self.chat)
        window.frame(Self.size, scale: 1, time: 0)
        click(CGPoint(x: 150, y: 25), window, at: 1)
        click(CGPoint(x: 26, y: 25), window, at: 2, during: {
            _ = window.send("escape")
            window.frame(Self.size, scale: 1, time: 2.05)
        })
        window.type("a")
        XCTAssertEqual(window.value("draft").asString, "a")
    }

    func testPageKeysScrollTheChatWhileTheMessageHasTheFocus() throws {
        let app = try sample(), window = try XCTUnwrap(app.window)
        defer { Desktop.screen = nil }
        let history = try embed("VStack { ScrollView { VStack { for i in range(100) { Rect().frame(width: 50, height: 40) } } }.fillWidth().fillHeight() }.fillWidth().fillHeight()", "history", app)
        app.show(Self.chat)
        window.frame(Self.size, scale: 1, time: 0)
        XCTAssertTrue(window.focus(on: "draft"))
        window.type("half")
        try press("pagedown", window, at: 1)
        let list = try XCTUnwrap(history.scroller)
        XCTAssertGreaterThan(list.scrollOffset.y, 0)
        try press("pageup", window, at: 2)
        XCTAssertEqual(list.scrollOffset.y, 0)
        XCTAssertTrue(window.editing)
        XCTAssertEqual(window.value("draft").asString, "half")
    }

    func testNothingHoldsAClientThatIsGone() throws {
        weak var app: ClientApp?
        func open() throws { app = try SampleApp(self, opensSettings: false).app }
        try open()
        XCTAssertNil(app)
    }

    func testOnlyMarkedAnimationsTakeTheTextColor() {
        XCTAssertTrue(["lottie:menu_reply:menu", "lottie:menu_reply:menu:hot", "lottie:ton_logo:tint:loop"].allSatisfy(Painter.takesColor))
        XCTAssertFalse(["lottie:menu", "lottie:duck_empty", "lottie:menu_add:still", "gif:sample:menu"].contains(where: Painter.takesColor))
    }

    func testWarningSurvivesWithoutErrorOutput() {
        var recorded: [String] = []
        Log.record = { recorded.append($0) }
        defer { Log.record = nil }
        withoutErrorOutput { Log.warn("picture") }
        XCTAssertEqual(recorded, ["picture"])
    }

    func testPreparedOutputTakesWritesThatCannotFail() {
        withoutErrorOutput {
            client_output_prepare()
            FileHandle.standardError.write(Data("dropped\n".utf8))
        }
    }

    #if !os(macOS)
    func testTimerFiresFromTheMainQueueAlone() {
        var ticks = 0
        let timer = ClientTimer(0.01, repeats: true) { ticks += 1 }
        let end = Date().addingTimeInterval(5)
        while ticks < 3, Date() < end {
            Thread.sleep(forTimeInterval: 0.01)
            client_main_queue_drain()
        }
        XCTAssertGreaterThanOrEqual(ticks, 3)
        withExtendedLifetime(timer) {}
    }
    #endif

    #if os(Windows)
    func testTimesFollowTheSystemClock() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["TZ"] != nil)
        ClientLabels.useSystemTimeZone()
        var now = time_t(Date().timeIntervalSince1970), local = tm()
        _localtime64_s(&local, &now)
        let date = Date(timeIntervalSince1970: TimeInterval(now)), formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        XCTAssertEqual(formatter.string(from: date), String(format: "%02d:%02d", local.tm_hour, local.tm_min))
        XCTAssertEqual(Calendar.current.component(.hour, from: date), Int(local.tm_hour))
        XCTAssertEqual(TimeZone.current.secondsFromGMT(for: date), NSTimeZone.default.secondsFromGMT(for: date))
        XCTAssertNil(ProcessInfo.processInfo.environment["TZ"])
    }
    #endif

    func testOnlyPassingFailuresAreTriedAgain() {
        XCTAssertTrue([IsolatedServiceError.overloaded, .deadlineExceeded, .timeLimitExceeded, .connectionLost].allSatisfy(\.mayPass))
        XCTAssertFalse([IsolatedServiceError.unavailable, .invalidRequest, .invalidReply].contains(where: \.mayPass))
    }

    func testMixedGroupActivitiesShowBothShortNamesInOrder() throws {
        let labels = try labels()
        let alice = SamplePeers.user(2).withUpdatedNames(firstName: "Alice", lastName: "Smith")
        let bob = SamplePeers.user(3).withUpdatedNames(firstName: nil, lastName: "Bob")
        XCTAssertEqual(labels.activity([(alice, .typingText), (bob, .choosingSticker)], group: true), "Alice, Bob")
        XCTAssertEqual(labels.activity([(bob, .choosingSticker), (alice, .typingText)], group: true), "Bob, Alice")
        XCTAssertEqual(labels.activity([(alice, .typingText), (bob, .typingText)], group: true), labels.text("Peer.Activity.Chat.Multi.TypingText1", "Alice Smith", "1"))
        XCTAssertEqual(labels.activity([(alice, .typingText)], group: true), "Alice Smith is typing")
        XCTAssertEqual(labels.activity([(alice, .typingText), (bob, .choosingSticker)], group: false), "typing")
    }

    func testLengthTakesAnyNumber() throws {
        let labels = try labels()
        XCTAssertEqual(labels.length(65.4), "1:05")
        XCTAssertEqual([Double.nan, -.infinity, -5].map { labels.length($0) }, ["0:00", "0:00", "0:00"])
        XCTAssertEqual([Double.infinity, 1e300].map { labels.length($0) }, ["99:59:59", "99:59:59"])
        XCTAssertEqual(labels.length(3599.0), "59:59")
        XCTAssertEqual(labels.length(3600.0), "1:00:00")
        XCTAssertEqual(labels.length(4503.0), "1:15:03")
        XCTAssertEqual(labels.length(36000.0), "10:00:00")
        XCTAssertEqual(labels.length(359_999.0), "99:59:59")
    }

    func testEntitiesOutsideTheTextAreCut() {
        let text = "a👩‍👩‍👧b\n"
        for lower in 0 ... 14 {
            for upper in lower ... 15 {
                for type in [MessageTextEntityType.BlockQuote(isCollapsed: false), .Pre(language: nil), .Mention, .Url] {
                    let paragraphs = ClientParagraph.read(text, [MessageTextEntity(range: lower ..< upper, type: type), MessageTextEntity(range: 2 ..< 900, type: .Bold)], side: "incoming")
                    XCTAssertFalse(paragraphs.isEmpty)
                }
            }
        }
    }

    func testPeaksTakeAnyWaveform() {
        for count in 0 ... 20 { XCTAssertEqual(ClientItem.peaks(Data(repeating: 255, count: count)), Array(repeating: 31, count: count * 8 / 5)) }
    }
}
