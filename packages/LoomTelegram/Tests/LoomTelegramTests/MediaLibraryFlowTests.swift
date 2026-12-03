import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class MediaLibraryFlowTests: XCTestCase {
    let source = """
    import media
    state items = [["id": "1_0_10"], ["id": "1_0_11"]]
    state audio = ["id": "", "playing": false] from media.audio()
    state previewed = ""
    on audioNotQueued(id) { previewed = id }
    VStack {
        for m in items key m.id {
            HStack {
                Image(m.id == audio.id && audio.playing ? "icon.storage_music_pause" : "icon.storage_music_play").id("play" + m.id).onTap { media.playOrPause(m.id) }
                Text(m.id)
            }
        }
    }
    """

    func testAudioStateFollowsThePlayerAndUnqueuedMessagesReplyToTheScreen() throws {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        var stopped = false
        let queue: Set<String> = ["1_0_10"]
        var toggled: [String] = []
        libraries.implementSource("media.audio") { _, _, update in
            push = update
            update(.record(["id": .string(""), "playing": .bool(false)]))
            return { stopped = true }
        }
        libraries.implementAction("media.playOrPause") { args, call in
            let id = args[0].text
            if queue.contains(id) { toggled.append(id) } else { call.send("audioNotQueued", [.string(id)]) }
        }
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "media needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        func element(_ id: String) throws -> Element {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return try XCTUnwrap(found)
        }
        XCTAssertEqual(try element("play1_0_10").style.image, "icon.storage_music_play")
        push?(.record(["id": .string("1_0_10"), "playing": .bool(true)]))
        _ = runtime.flush()
        XCTAssertEqual(try element("play1_0_10").style.image, "icon.storage_music_pause")
        XCTAssertEqual(try element("play1_0_11").style.image, "icon.storage_music_play")

        let first = try element("play1_0_10")
        runtime.perform(action: try XCTUnwrap(first.style.onTap), on: first)
        XCTAssertEqual(toggled, ["1_0_10"])
        let second = try element("play1_0_11")
        runtime.perform(action: try XCTUnwrap(second.style.onTap), on: second)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "previewed"), .string("1_0_11"))
        runtime.stopSources()
        XCTAssertTrue(stopped)
    }
}
