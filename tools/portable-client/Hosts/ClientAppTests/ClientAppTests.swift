@testable import ClientApp
import ClientPlatform
import Foundation
import ImageDecodeIsolated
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
        let strings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized
        return ClientLabels(try Environment(strings), account: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)))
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

    func testLengthTakesAnyNumber() throws {
        let labels = try labels()
        XCTAssertEqual(labels.length(65.4), "1:05")
        XCTAssertEqual([Double.nan, -.infinity, -5].map { labels.length($0) }, ["0:00", "0:00", "0:00"])
        XCTAssertEqual([Double.infinity, 1e300].map { labels.length($0) }, ["5999:59", "5999:59"])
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
