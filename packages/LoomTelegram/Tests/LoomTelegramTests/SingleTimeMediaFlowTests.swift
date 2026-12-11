import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class SingleTimeMediaFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "A view-once voice message plays in a 220x60 bubble and a round video in a 250x250 circle, centred over the blurred full-screen modal.",
        "The pill 40 pt from the bottom reads Delete and Close for an incoming message and Close for an outgoing one; it stops playback, and the finished media closes the viewer.",
        "The content is marked consumed when the viewer opens.",
        "The viewer closes when playback finishes, when the message is deleted, or when it is closed (Esc), each time with the dust effect on the media."
    ]

    private final class Calls {
        var actions: [String] = []
        var exists: ((Value) -> Void)?
    }

    private var screenFile: URL {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        return packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.view_once")
    }

    func testPackagedViewerLeavesFullscreenBlurVisible() throws {
        let binary = try LoomScreenBuild.binary(at: screenFile.appendingPathExtension("loomb"), profile: .telegram)
        let document = try Document(data: binary)
        XCTAssertEqual(document.meta["fullScreen"], .bool(true))
        XCTAssertEqual(document.meta["backdrop"], .string("blur"))
        XCTAssertEqual(document.meta["modalBackground"], .string("clear"))
        XCTAssertEqual(document.meta["background"], .string("clear"))
    }

    private func runtime(voice: Bool = true, incoming: Bool = true) throws -> (LoomRuntime, Calls) {
        let source = try String(contentsOf: screenFile.appendingPathExtension("loom"), encoding: .utf8)
        let calls = Calls()
        let libraries = LoomTelegramLibraries.registry()
        for name in ["viewOnce.consume", "viewOnce.stop", "viewOnce.dust"] {
            libraries.implementAction(name) { _, _ in calls.actions.append(name) }
        }
        libraries.implementSource("viewOnce.exists") { _, _, update in
            calls.exists = update
            update(.bool(true))
            return {}
        }
        libraries.implementAction("ui.done") { _, _ in calls.actions.append("done") }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        XCTAssertEqual(document.meta["fullScreen"], .bool(true))
        XCTAssertEqual(document.meta["backdrop"], .string("blur"))
        let runtime = LoomRuntime(document: document, initialState: ["audioVoiceFlags": .list([.bool(voice)]), "incoming": .bool(incoming)], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    func testVoiceAndVideoMedia() throws {
        let (voice, _) = try runtime(voice: true)
        XCTAssertEqual(element(voice, "media")?.style.image, "viewOnce:voice")
        let (video, _) = try runtime(voice: false)
        XCTAssertEqual(element(video, "media")?.style.image, "viewOnce:video")
    }

    func testCloseTitle() throws {
        let (incoming, _) = try runtime(incoming: true)
        XCTAssertEqual(element(incoming, "close")?.style.text, "Chat.Voice.Single.DeleteAndClose")
        let (outgoing, _) = try runtime(incoming: false)
        XCTAssertEqual(element(outgoing, "close")?.style.text, "Chat.Voice.Single.Close")
    }

    func testAppearConsumes() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("appear", []))
        XCTAssertEqual(calls.actions, ["viewOnce.consume"])
    }

    func testCloseButtonStopsAndFinishedMediaCloses() throws {
        let (runtime, calls) = try runtime()
        let close = try XCTUnwrap(element(runtime, "close"))
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["viewOnce.stop"])
        XCTAssertTrue(runtime.handle("media", [.string("finished")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["viewOnce.stop", "viewOnce.dust", "done"])
        XCTAssertTrue(runtime.handle("close", []))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["viewOnce.stop", "viewOnce.dust", "done"])
    }

    func testDeletedMessageCloses() throws {
        let (runtime, calls) = try runtime()
        calls.exists?(.bool(false))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["viewOnce.dust", "done"])
    }

    func testEscapeClosesWithDust() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("close", []))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["viewOnce.dust", "done"])
    }
}
