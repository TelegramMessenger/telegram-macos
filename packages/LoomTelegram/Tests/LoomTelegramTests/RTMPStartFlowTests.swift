import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class RTMPStartFlowTests: XCTestCase {
    private final class Calls {
        var update: ((Value) -> Void)?
        var peerIds: [Value] = []
        var actions: [String] = []
        var menu: [Value] = []
        var results: [Value] = []
        var cancellations = 0
    }

    private let peerId = Value.int(4_294_967_300)
    private let serverURL = "rtmps://stream.example.test/live"
    private let streamKey = "sample-stream-key"

    private var credentials: Value {
        .record(["status": .string("ready"), "reference": .string("test-reference"), "keyLength": .int(streamKey.count)])
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.rtmpstart.loom"), encoding: .utf8)
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("rtmp.credentials") { args, _, update in
            calls.peerIds.append(contentsOf: args)
            calls.update = update
            return { calls.cancellations += 1 }
        }
        libraries.implement("rtmp.credential") { [serverURL, streamKey] args in
            XCTAssertEqual(args.first, .string("test-reference"))
            switch args.last?.text {
            case "server-url": return .string(serverURL)
            case "stream-key": return .string(streamKey)
            default: return .string("")
            }
        }
        libraries.implementAction("rtmp.copyCredential") { args, _ in calls.actions.append("copy \(args[0].text)") }
        libraries.implementAction("ui.toast") { args, _ in calls.actions.append("toast \(args[0].text)") }
        libraries.implementAction("ui.menu") { args, _ in calls.menu = args }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(contentsOf: args) }
        let document = try Document(data: LoomCompiler.compile(source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "VoiceChat.RTMP.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("VoiceChat.RTMP.OK"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["headerContentInset"], .int(56))
        XCTAssertEqual(document.meta["analytics"], .string("group_call.stream_setup"))
        let runtime = LoomRuntime(document: document, initialState: ["peerId": peerId], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func ready(_ calls: Calls) throws {
        try XCTUnwrap(calls.update)(credentials)
    }

    private func element(_ root: Element, id: String) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element($0, id: id) }.first
    }

    private func texts(_ root: Element) -> [String] {
        root.kind == .text ? [root.style.text] : root.children.flatMap(texts)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime.root, id: id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    func testLoadedRowsCopyTheOriginalValuesAndToggleKeyVisibility() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(calls.peerIds, [peerId])
        XCTAssertNotNil(element(runtime.root, id: "loading"))
        try ready(calls)
        _ = runtime.flush()
        XCTAssertNil(element(runtime.root, id: "loading"))
        XCTAssertTrue(texts(runtime.root).contains(serverURL))
        XCTAssertTrue(texts(runtime.root).contains(String(repeating: "*", count: streamKey.count / 2)))
        XCTAssertFalse(texts(runtime.root).contains(streamKey))
        let keyRow = try XCTUnwrap(element(runtime.root, id: "stream-key"))
        XCTAssertEqual(keyRow.style.accessibilityAction, "VoiceOver.Common.Show")

        try tap(runtime, "server-url")
        try tap(runtime, "stream-key-copy")
        runtime.perform(action: try XCTUnwrap(keyRow.style.onMenu), on: keyRow)
        XCTAssertEqual(calls.menu, [.string("copyCredential"), .list([.record(["id": .string("stream-key"), "title": .string("Context.Alert.Copied"), "icon": .string("menu_copy")])])])
        XCTAssertTrue(runtime.handle("copyCredential", [.string("stream-key")]))
        XCTAssertEqual(calls.actions, ["copy \(serverURL)", "toast Share.Link.Copied", "copy \(streamKey)", "toast Share.Link.Copied", "copy \(streamKey)", "toast Share.Link.Copied"])
        XCTAssertEqual(runtime.value(of: "hideKey"), .bool(true))

        try tap(runtime, "key-visibility")
        XCTAssertEqual(runtime.value(of: "hideKey"), .bool(false))
        XCTAssertTrue(texts(runtime.root).contains(streamKey))
        XCTAssertEqual(runtime.value(of: "credentials"), credentials)
        XCTAssertEqual(keyRow.style.accessibilityAction, "VoiceOver.Common.Hide")
        runtime.perform(action: try XCTUnwrap(keyRow.style.onAccessibilityAction), on: keyRow)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "hideKey"), .bool(true))
        XCTAssertFalse(texts(runtime.root).contains(streamKey))
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testPrimaryCompletesOnlyOnceWhileCredentialsAreLoading() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [.bool(true)])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
        try ready(calls)
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [.bool(true)])
    }

    func testFailureShowsErrorAndClosingCancelsTheSource() throws {
        let calls = Calls()
        var runtime: LoomRuntime? = try screen(calls)
        try XCTUnwrap(calls.update)(.record(["status": .string("error")]))
        _ = runtime?.flush()
        let root = try XCTUnwrap(runtime?.root)
        XCTAssertTrue(texts(root).contains("UnknownError"))
        XCTAssertNil(element(root, id: "loading"))
        XCTAssertNil(element(root, id: "server-url"))
        XCTAssertNil(element(root, id: "stream-key"))
        XCTAssertEqual(runtime?.handle("primary"), true)
        XCTAssertEqual(runtime?.value(of: "submitted"), .bool(true))
        XCTAssertEqual(runtime?.handle("primary"), true)
        runtime = nil
        XCTAssertEqual(calls.cancellations, 1)
        XCTAssertEqual(calls.results, [.bool(true)])
        XCTAssertTrue(calls.actions.isEmpty)
    }

    func testCredentialsRequireAppTrust() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testLegacyEntriesTitleOrderAndIcons() throws {
        func ids(_ root: Element) -> [String] {
            var result: [String] = []
            root.forEachDescendant { if !$0.style.id.isEmpty { result.append($0.style.id) } }
            return result
        }
        func images(_ root: Element) -> [String] {
            var result: [String] = []
            root.forEachDescendant { if $0.kind == .image { result.append($0.style.image) } }
            return result
        }
        func dividers(_ root: Element) -> Int {
            var count = 0
            root.forEachDescendant { if $0.kind == .divider { count += 1 } }
            return count
        }

        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(ids(runtime.root), ["loading"])
        XCTAssertEqual(texts(runtime.root), ["VoiceChat.RTMP.Info"])

        try ready(calls)
        _ = runtime.flush()
        XCTAssertEqual(ids(runtime.root), ["server-url", "server-url-copy", "stream-key", "key-visibility", "stream-key-copy"])
        XCTAssertEqual(texts(runtime.root), [
            "VoiceChat.RTMP.Info",
            "VoiceChat.RTMP.ServerURL",
            serverURL,
            "VoiceChat.RTMP.StreamKey",
            String(repeating: "*", count: streamKey.count / 2),
            "VoiceChat.RTMP.Desc",
        ])
        XCTAssertEqual(images(runtime.root), ["icon.fastCopyLink", "icon.eyeOn", "icon.fastCopyLink"])
        XCTAssertEqual(dividers(runtime.root), 1)

        try tap(runtime, "key-visibility")
        XCTAssertEqual(ids(runtime.root), ["server-url", "server-url-copy", "stream-key", "key-visibility", "stream-key-copy"])
        XCTAssertEqual(texts(runtime.root), [
            "VoiceChat.RTMP.Info",
            "VoiceChat.RTMP.ServerURL",
            serverURL,
            "VoiceChat.RTMP.StreamKey",
            streamKey,
            "VoiceChat.RTMP.Desc",
        ])
        XCTAssertEqual(images(runtime.root), ["icon.fastCopyLink", "icon.eyeOff", "icon.fastCopyLink"])
    }
}
