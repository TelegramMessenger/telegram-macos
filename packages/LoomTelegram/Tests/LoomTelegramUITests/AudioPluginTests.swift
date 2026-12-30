import XCTest
import LoomAudio
import LoomCompiler
@testable import LoomCore
import LoomTelegram
@testable import LoomUI
import Loom2D
import Loom3D

final class AudioGalleryTests: XCTestCase {
    private let probe = """
    state heard = 0
    state song = false
    on listen(name) { heard = audio.voices(); song = audio.playing(name) }

    """

    private func hears(_ view: LoomView, voices: Int, song: String = "") -> Bool {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            _ = view.runtime.handle("listen", [.string(song)])
            view.updateNow()
            if (view.runtime.value(of: "heard")?.asInt ?? -1) >= voices, song.isEmpty || view.runtime.value(of: "song") == .bool(true) { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        } while Date() < deadline
        return false
    }

    private func elements(_ view: LoomView) -> [Element] {
        var elements: [Element] = [view.runtime.root]
        view.runtime.root.forEachDescendant { elements.append($0) }
        return elements
    }

    private func option(_ name: String, of value: Value) -> Value? {
        guard case let .record(options) = value else { return nil }
        return options[name]
    }

    func testAudioGalleryPagesPlayTheirSounds() throws {
        LoomAudio.install()
        Loom2D.install()
        Loom3D.install()
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures")
        for id in ["audio-effects", "audio-music", "audio-2d", "audio-3d", "audio-pause"] {
            var source = try String(contentsOf: fixtures.appendingPathComponent("\(id).loom"), encoding: .utf8)
            source.insert(contentsOf: probe, at: try XCTUnwrap(source.range(of: "state ")).lowerBound)
            let view = LoomView(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram), frame: CGRect(x: 0, y: 0, width: 640, height: 720), trust: .app)
            view.startSources()
            view.updateNow()
            switch id {
            case "audio-effects":
                XCTAssertTrue(hears(view, voices: 0), id)
                XCTAssertEqual(view.runtime.value(of: "heard"), .int(0), id)
                XCTAssertTrue(view.runtime.handle("key", [.string("space")]), id)
                XCTAssertTrue(hears(view, voices: 1), id)
            case "audio-music":
                XCTAssertTrue(hears(view, voices: 0, song: "builtin:music1"), id)
            case "audio-pause":
                XCTAssertTrue(hears(view, voices: 1, song: "builtin:music1"), id)
            case "audio-2d":
                XCTAssertTrue(hears(view, voices: 1), id)
                let all = elements(view)
                let listener = try XCTUnwrap(all.compactMap { option("listener", of: $0.style.audio)?.asString }.first, id)
                XCTAssertTrue(all.contains { !listener.isEmpty && $0.style.id == listener }, id)
            default:
                view.advancePageScene(by: 1.0 / 60)
                XCTAssertTrue(hears(view, voices: 1), id)
                let engine = try XCTUnwrap(elements(view).first { option("loop", of: $0.style.sound)?.isTruthy == true }, id)
                XCTAssertTrue(sequence(first: engine, next: \.parent).contains { $0.kind == .scene3D }, id)
            }
        }
    }

    func testTheHapticsPageCompiles() throws {
        let page = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/haptics.loom")
        let document = try LoomCompiler.compile(String(contentsOf: page, encoding: .utf8), prelude: LoomPrelude.telegram)
        XCTAssertTrue(document.functions.contains("haptic.tap"))
        XCTAssertTrue(document.functions.contains("haptic.pattern"))
        XCTAssertTrue(document.functions.allSatisfy { !$0.hasPrefix("audio.") })
    }
}
