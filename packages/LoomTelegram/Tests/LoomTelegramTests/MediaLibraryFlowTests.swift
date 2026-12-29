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

    func testSharedMediaAccessibility() throws {
        final class Italian: LoomEnvironment {
            let loomLocale = Locale(identifier: "it_IT")
            let loomTimeZone = TimeZone(secondsFromGMT: 0)!
            func localized(_ key: String) -> String { key == "FileSize.KB" ? "%@ KB" : key }
        }
        let libraries = LoomTelegramLibraries.registry()
        let file = featureLoomFile("PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom")
        let doc = try compileFeatureLoom(file, libraries: libraries)
        let runtime = LoomRustSession(document: doc, environment: Italian(), libraries: libraries, trust: .app)
        runtime.set("data", ["timeDifference": 1, "decimalSeparator": ",", "selecting": false, "rows": [
            ["id": "doc", "kind": "file", "title": "Plan", "postedAt": 1704067200, "bytes": 1536, "status": "", "thumb": ""],
            ["id": "local", "kind": "file", "title": "Notes", "postedAt": 1704153600, "bytes": 2048, "status": "local", "complete": true, "fileProtected": false, "thumb": ""],
            ["id": "song", "kind": "music", "title": "Track", "performer": "Artist", "duration": 65, "thumb": ""],
            ["id": "clip", "kind": "voice", "postedAt": 1704067201, "author": "Radio", "consumed": false, "status": "local", "thumb": ""]
        ]])
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        XCTAssertEqual(runtime.fixtureElement("finder_local")?.style.text, "Context.ShowInFinder")
        for (id, label, value) in [("doc", "Plan", "1,5 KB • 31 dic 2023"), ("local", "Notes", "2 KB • 1 gen 2024"),
                                   ("song", "Track", "01:05 • Artist"), ("clip", "1 gen 2024", "Radio")] {
            let style = try XCTUnwrap(runtime.fixtureElement(id), id).style
            XCTAssertEqual(style.accessibilityLabel, label, id)
            XCTAssertEqual(style.accessibilityValue, .string(value), id)
        }
    }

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
        let runtime = LoomRustSession(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertEqual(runtime.fixtureElement("play1_0_10")?.style.image, "icon.storage_music_play")
        push?(.record(["id": .string("1_0_10"), "playing": .bool(true)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.fixtureElement("play1_0_10")?.style.image, "icon.storage_music_pause")
        XCTAssertEqual(runtime.fixtureElement("play1_0_11")?.style.image, "icon.storage_music_play")

        let first = try XCTUnwrap(runtime.fixtureElement("play1_0_10"))
        runtime.perform(action: try XCTUnwrap(first.style.onTap), on: first)
        XCTAssertEqual(toggled, ["1_0_10"])
        let second = try XCTUnwrap(runtime.fixtureElement("play1_0_11"))
        runtime.perform(action: try XCTUnwrap(second.style.onTap), on: second)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "previewed"), .string("1_0_11"))
        runtime.stopSources()
        XCTAssertTrue(stopped)
    }
}
