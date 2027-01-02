import XCTest
import LoomAudio
import LoomCompiler
@testable import LoomCore
import LoomTelegram
@testable import LoomUI
import Loom2D
import Loom3D

private let probe = """
state heard = -1
state playing = false
on listen(name) {
    heard = audio.voices()
    playing = audio.playing(name)
}

"""

private func send(_ view: any LoomPageView, _ key: String, to handler: String = "key") {
    XCTAssertTrue(view.runtime.handle(handler, [.string(key)]), "\(handler) \(key)")
    view.updateNow()
}

private func check(_ view: any LoomPageView, _ count: Int, _ name: String, _ playing: Bool = true, line: UInt = #line) {
    send(view, name, to: "listen")
    XCTAssertEqual(view.runtime.value(of: "heard"), .int(count), name, line: line)
    XCTAssertEqual(view.runtime.value(of: "playing"), .bool(playing), name, line: line)
}

private func waitForSound(_ view: any LoomPageView, _ name: String) {
    let deadline = Date().addingTimeInterval(10)
    repeat {
        send(view, name, to: "listen")
        if view.runtime.value(of: "playing") == .bool(true) { return }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    } while Date() < deadline
}

private func option(_ name: String, of value: Value) -> Value? {
    guard case let .record(options) = value else { return nil }
    return options[name]
}

private func fixture(_ name: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures")
    return try String(contentsOf: root.appendingPathComponent("\(name).loom"), encoding: .utf8)
}

final class AudioPluginTests: XCTestCase {
    private func page(_ body: String, trust: LoomTrust = .app, sounds: LoomAudioAssetSource? = nil) throws -> any LoomPageView {
        LoomAudio.install()
        let source = body.replacingOccurrences(of: "import audio\n", with: "", options: .anchored)
        let doc = try LoomCompiler.compile("import audio\n" + probe + source)
        let view = LoomPlatformView.openPage(document: doc, frame: CGRect(x: 0, y: 0, width: 400, height: 400), startsSources: false, rendersInitially: false)
        view.runtime.trust = trust
        view.sounds = sounds
        view.runtime.activateSources()
        view.updateNow()
        return view
    }

    func testAppliesOnlyToAudioDocuments() throws {
        let plain = try LoomCompiler.compile(#"Text("hi")"#)
        XCTAssertFalse(plain.uses(.sound, .audio))
        XCTAssertFalse(plain.functions.contains { $0.hasPrefix("audio.") })
        XCTAssertTrue(try LoomCompiler.compile(#"Text("hi").sound("builtin:blip")"#).uses(.sound))
        XCTAssertTrue(try LoomCompiler.compile("VStack {}.audio(volume: 0.5)").uses(.audio))
        let action = try LoomCompiler.compile("import audio\non key(code) { audio.play(\"builtin:coin\") }\nText(\"x\")")
        XCTAssertTrue(action.functions.contains("audio.play"))
    }

    func testAppearanceOneShotAndTrigger() throws {
        let view = try page(fixture("audio-trigger"))
        check(view, 0, "builtin:blip", false)
        check(view, 0, "builtin:hit", false)
        send(view, "a")
        check(view, 1, "builtin:hit")
        view.updateNow()
        check(view, 1, "builtin:hit")
        send(view, "a")
        check(view, 2, "builtin:hit")
    }

    func testSpawnedElementsPlayOnAppearance() throws {
        let shots = try fixture("audio-shots")
        let limited = try page(shots)
        for count in [1, 2, 2] {
            send(limited, "spawn")
            check(limited, count, "builtin:laser")
        }

        let view = try page(shots)
        check(view, 0, "builtin:laser", false)
        send(view, "spawn")
        check(view, 1, "builtin:laser")
        send(view, "builtin:coin")
        check(view, 2, "builtin:coin")
        send(view, "spawn")
        check(view, 3, "builtin:laser")
        send(view, "spawn")
        check(view, 3, "builtin:coin")
        send(view, "builtin:hit")
        check(view, 3, "builtin:coin", false)
        check(view, 3, "builtin:hit")
    }

    func testLoopFollowsPlayingAndPitch() throws {
        let view = try page(fixture("audio-loop"))
        let car = try XCTUnwrap(view.element(withId: "car"))
        check(view, 1, "builtin:engine")
        XCTAssertEqual(option("loop", of: car.style.sound), .bool(true))
        XCTAssertEqual(option("pitch", of: car.style.sound)?.asDouble, 1)
        send(view, "b")
        XCTAssertTrue(view.element(withId: "car") === car)
        XCTAssertEqual(option("pitch", of: car.style.sound)?.asDouble, 2)
        check(view, 1, "builtin:engine")
        send(view, "a")
        check(view, 0, "builtin:engine", false)
        XCTAssertTrue(view.element(withId: "car") === car)
        send(view, "a")
        check(view, 1, "builtin:engine")
    }

    func testRemovedEmitterStopsItsLoop() throws {
        let view = try page(fixture("audio-emitter"))
        check(view, 1, "builtin:hum")
        XCTAssertNotNil(view.element(withId: "motor"))
        send(view, "remove")
        XCTAssertNil(view.element(withId: "motor"))
        check(view, 0, "builtin:hum", false)
    }

    func testDeclarativeMusicChangesTrack() throws {
        let view = try page(fixture("audio-track"))
        let mix = try XCTUnwrap(view.element(withId: "mix"))
        XCTAssertEqual(option("musicVolume", of: mix.style.audio)?.asDouble, 0.7)
        XCTAssertEqual(option("crossfade", of: mix.style.audio)?.asDouble, 0.5)
        check(view, 0, "builtin:blip")
        send(view, "x")
        check(view, 0, "builtin:coin")
        check(view, 0, "builtin:blip", false)
    }

    func testImperativeLibrary() throws {
        let view = try page(fixture("audio-actions"))
        send(view, "z")
        send(view, "p")
        check(view, 1, "builtin:coin")
        send(view, "s")
        check(view, 2, "eng")
        send(view, "q")
        XCTAssertEqual(view.runtime.value(of: "seconds")?.asDouble ?? 0, 0.32, accuracy: 0.001)
        send(view, "x")
        check(view, 1, "eng", false)
        send(view, "m")
        check(view, 1, "builtin:hum")
        send(view, "v")
        check(view, 1, "builtin:hum")
        send(view, "s")
        send(view, "f")
        check(view, 1, "eng", false)
        send(view, "a")
        check(view, 0, "builtin:coin", false)
        send(view, "r")
        send(view, "s")
        send(view, "f")
        check(view, 1, "eng")
    }

    private final class Sounds: LoomAudioAssetSource {
        let audioAssetScope = UUID().uuidString
        var audioAllowed = true
        var data: [String: Data] = [:]
        var asked: [String] = []
        func audioPayloadData(named name: String) -> Data? {
            asked.append(name)
            return data[name]
        }
    }

    private let payload = Data(Array("TGA1".utf8) + [1, 0, 1, 0, 0xc0, 0x5d, 0, 0, 0x60, 9, 0, 0] + (0..<2400).flatMap { _ in [0xcd, 0xcc, 0x4c, 0x3e] as [UInt8] })

    func testUntrustedDocumentsAreLimited() throws {
        let source = try fixture("audio-limits")
        let previous = LoomAudio.soundLoader
        defer { LoomAudio.soundLoader = previous }
        let name = UUID().uuidString
        LoomAudio.soundLoader = { [payload] key, reply in reply(key == name ? payload : nil) }
        let app = try page(source)
        send(app, name)
        waitForSound(app, name)
        check(app, 1, name)
        check(app, 1, "builtin:hum")
        let view = try page(source, trust: .untrusted)
        check(view, 0, "builtin:hum", false)
        send(view, name)
        check(view, 0, name, false)
        send(view, "builtin:blip", to: "play")
        check(view, 1, "builtin:blip")
        send(view, "builtin:blip", to: "stop")
        check(view, 0, "builtin:blip", false)
        for (i, sound) in ["blip", "laser", "engine", "hit", "coin"].enumerated() {
            send(view, "builtin:" + sound)
            check(view, min(i + 1, 4), "builtin:" + sound, i < 4)
        }
        check(view, 4, "builtin:blip")
    }

    func testPluginSoundsComeFromTheirSourceOnly() throws {
        let sounds = Sounds()
        sounds.data["jump.wav"] = payload
        let previous = LoomAudio.soundLoader
        defer { LoomAudio.soundLoader = previous }
        LoomAudio.soundLoader = { [payload] _, reply in reply(payload) }
        let app = try page(fixture("audio-files"))
        send(app, "app-sound")
        waitForSound(app, "app-sound")
        check(app, 1, "app-sound")
        let view = try page(fixture("audio-files"), trust: .user, sounds: sounds)
        send(view, "jump.wav")
        check(view, 1, "jump.wav")
        send(view, "jump.wav", to: "measure")
        XCTAssertEqual(view.runtime.value(of: "seconds")?.asDouble ?? 0, 0.1, accuracy: 0.005)
        send(view, "app-sound")
        check(view, 1, "app-sound", false)
        XCTAssertEqual(sounds.asked, ["jump.wav", "app-sound"])
        send(view, "jump.wav", to: "stop")
        check(view, 0, "jump.wav", false)
        sounds.audioAllowed = false
        send(view, "builtin:blip")
        check(view, 0, "builtin:blip", false)
        sounds.audioAllowed = true
        send(view, "builtin:blip")
        check(view, 1, "builtin:blip")
    }

    func testRejectsMalformedPluginPayloads() throws {
        var bad = payload
        bad.replaceSubrange(20..<24, with: [0xff, 0xff, 0xc0, 0x7f])
        let sounds = Sounds()
        sounds.data = ["bad.wav": bad, "short.wav": Data([1, 2, 3]), "../x.wav": payload, "good.wav": payload]
        let view = try page(fixture("audio-files"), trust: .user, sounds: sounds)
        for name in ["bad.wav", "short.wav", "../x.wav", "missing.wav"] {
            send(view, name)
            check(view, 0, name, false)
            send(view, name, to: "measure")
            XCTAssertEqual(view.runtime.value(of: "seconds")?.asDouble, -1, name)
        }
        XCTAssertEqual(Set(sounds.asked), ["bad.wav", "short.wav", "missing.wav"])
        send(view, "good.wav")
        check(view, 1, "good.wav")
    }

    func testMutedHostSilencesEverything() throws {
        let previous = LoomAudio.muted
        defer { LoomAudio.muted = previous }
        let sounds = Sounds()
        sounds.data["jump.wav"] = payload
        for source in [nil, sounds] {
            let sound = source == nil ? "builtin:blip" : "jump.wav"
            LoomAudio.muted = true
            let view = try page(fixture("audio-emitter"), sounds: source)
            check(view, 0, "builtin:hum", false)
            send(view, sound)
            check(view, 0, sound, false)
            LoomAudio.muted = false
            send(view, sound)
            check(view, 2, sound)
            check(view, 2, "builtin:hum")
        }
    }

    func testPositional2DFromLayout() throws {
        let view = try page(fixture("audio-positions"))
        check(view, 2, "builtin:hum")
        check(view, 2, "builtin:engine")
        XCTAssertLessThan(view.absoluteFrame(try XCTUnwrap(view.element(withId: "left"))).midX, 40)
        XCTAssertGreaterThan(view.absoluteFrame(try XCTUnwrap(view.element(withId: "right"))).midX, 360)
    }

    func testListenerElement2D() throws {
        let view = try page(fixture("audio-listener"))
        check(view, 1, "builtin:hum")
        let stage = try XCTUnwrap(view.element(withId: "stage"))
        let listener = try XCTUnwrap(option("listener", of: stage.style.audio)?.asString)
        let ear = try XCTUnwrap(view.element(withId: listener))
        XCTAssertEqual(ear.style.id, "hero")
        XCTAssertEqual(view.absoluteFrame(ear), view.absoluteFrame(try XCTUnwrap(view.element(withId: "source"))))
    }

    func testPhysicsBodiesAreSoundPositionsAndPauseFollowsTheGame() throws {
        Loom2D.install()
        let view = try page(fixture("audio-body"))
        XCTAssertTrue(view.runtime.document.uses(.physics))
        _ = try XCTUnwrap(view as? LoomMacPageView).display.advance(to: Date().timeIntervalSince1970 + 1.0 / 60)
        check(view, 1, "builtin:hum")
        let ball = try XCTUnwrap(view.element(withId: "ball"))
        var body = try XCTUnwrap(view.runtime.handle?.observe([.string("bodyDisplacement"), .string("ball")]))
        let x = try XCTUnwrap(view.pageRect(id: "ball", layoutOnly: true)).midX + ball.style.offsetX
        XCTAssertEqual(x + CGFloat(try XCTUnwrap(body.double())), 370, accuracy: 2)
        for paused in [true, false] {
            send(view, "p")
            _ = try XCTUnwrap(view as? LoomMacPageView).display.advance(to: Date().timeIntervalSince1970 + 1.0 / 60)
            send(view, "s")
            check(view, 2, "test")
            send(view, "f")
            check(view, paused ? 1 : 2, "test", !paused)
        }
    }

    func testScene3DNodesUseTheEnvironmentAndCameraListener() throws {
        Loom3D.install()
        let view = try page(fixture("audio-camera"))
        _ = try XCTUnwrap(view as? LoomMacPageView).display.advance(to: Date().timeIntervalSince1970 + 1.0 / 60)
        check(view, 1, "builtin:hum")
        let scene = try XCTUnwrap(view.element(withId: "scene"))
        let box = try XCTUnwrap(RenderedInspection.elements(in: scene, limit: 1) { $0.style.id == "box" }.first)
        XCTAssertEqual(box.style.id, "box")
        let camera = try XCTUnwrap(option("camera", of: scene.style.scene3d))
        XCTAssertEqual(option("position", of: camera), .list([.int(0), .int(0), .int(10)]))
        XCTAssertEqual(option("target", of: camera), .list([.int(0), .int(0), .int(0)]))
        XCTAssertEqual(option("position", of: box.style.node3d), .list([.int(4), .int(0), .int(0)]))
        XCTAssertEqual(option("range", of: scene.style.audio)?.asDouble, 40)
        XCTAssertEqual(option("spatial", of: scene.style.audio)?.asString, "hrtf")
    }

    func testDetachClosesTheSession() throws {
        let view = try page(#"Text("x").sound("builtin:hum", loop: true)"#)
        check(view, 1, "builtin:hum")
        weak var retired = view.runtime
        weak var session = view.runtime.handle
        XCTAssertNotNil(session)
        let quiet = try LoomCompiler.compile("import audio\n" + probe + #"Text("quiet")"#)
        view.update(context: LoomUIContext(theme: .light, localize: { $0 }), document: quiet)
        view.updateNow()
        XCTAssertNil(retired)
        XCTAssertNil(session)
        check(view, 0, "builtin:hum", false)
    }
}

final class AudioGalleryTests: XCTestCase {
    func testAudioGalleryPagesPlayTheirSounds() throws {
        LoomAudio.install()
        Loom2D.install()
        Loom3D.install()
        for id in ["audio-effects", "audio-music", "audio-2d", "audio-3d", "audio-pause"] {
            var source = try fixture(id)
            source.insert(contentsOf: probe, at: try XCTUnwrap(source.range(of: "state ")).lowerBound)
            let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
            let view = LoomPlatformView.openPage(document: doc, frame: CGRect(x: 0, y: 0, width: 640, height: 720), trust: .app)
            view.runtime.activateSources()
            view.updateNow()
            switch id {
            case "audio-effects":
                check(view, 0, "builtin:coin", false)
                send(view, "space")
                check(view, 1, "builtin:coin")
            case "audio-music", "audio-pause":
                waitForSound(view, "builtin:music1")
                check(view, id == "audio-music" ? 0 : 1, "builtin:music1")
            case "audio-2d":
                check(view, 1, "builtin:engine")
                let world = try XCTUnwrap(view.element(withId: "pos2d.physics"))
                XCTAssertEqual(option("listener", of: world.style.audio)?.asString, "ear")
                XCTAssertNotNil(view.element(withId: "ear"))
            default:
                _ = try XCTUnwrap(view as? LoomMacPageView).display.advance(to: Date().timeIntervalSince1970 + 1.0 / 60)
                check(view, 1, "builtin:engine")
                let scene = try firstElement(view, .scene3D)
                let engine = try XCTUnwrap(RenderedInspection.elements(in: scene, limit: 1) { $0.style.id == "engine" }.first)
                XCTAssertEqual(option("loop", of: engine.style.sound), .bool(true))
            }
        }
    }

    func testTheHapticsPageCompiles() throws {
        let document = try LoomCompiler.compile(fixture("haptics"), prelude: LoomPrelude.telegram)
        XCTAssertTrue(document.functions.contains("haptic.tap"))
        XCTAssertTrue(document.functions.contains("haptic.pattern"))
        XCTAssertTrue(document.functions.allSatisfy { !$0.hasPrefix("audio.") })
        XCTAssertFalse(document.uses(.sound, .audio))
    }
}
