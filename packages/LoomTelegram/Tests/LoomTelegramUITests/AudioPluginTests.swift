import XCTest
import Foundation
import AVFoundation
import simd
@testable import LoomAudio
import LoomAudioPayload
import LoomCompiler
import LoomCore
import LoomTools
import LoomTelegram
@testable import LoomUI
import Loom2D
@testable import Loom3D
import LoomGalleryDemos

final class AudioPluginTests: XCTestCase {
    var engine: LoomAudioEngine!

    override func setUp() {
        engine = LoomAudioEngine(offline: true)
        LoomAudioEngine.shared = engine
        LoomAudio.install()
        LoomAudio.muted = false
    }

    func view(_ source: String, trust: LoomTrust = .app, size: CGSize = CGSize(width: 400, height: 400), sounds: LoomAudioAssetSource? = nil) throws -> (LoomView, LoomAudioPlugin) {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: CGRect(origin: .zero, size: size), trust: trust)
        v.sounds = sounds
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomAudioPlugin.self))
        return (v, p)
    }

    func pump(_ p: LoomAudioPlugin, seconds: Double) {
        for _ in 0..<Int(seconds * 100) {
            engine.pump(frames: 480)
            p.tick()
        }
    }

    func testAppliesOnlyToAudioDocuments() throws {
        XCTAssertFalse(LoomAudioPlugin.applies(to: try LoomCompiler.compile("Text(\"hi\")")))
        XCTAssertTrue(LoomAudioPlugin.applies(to: try LoomCompiler.compile("Text(\"hi\").sound(\"builtin:blip\")")))
        XCTAssertTrue(LoomAudioPlugin.applies(to: try LoomCompiler.compile("VStack {}.audio(volume: 0.5)")))
        XCTAssertTrue(LoomAudioPlugin.applies(to: try LoomCompiler.compile("import audio\non key(code) { audio.play(\"builtin:coin\") }\nText(\"x\")")))
    }

    func testAppearanceOneShotAndTrigger() throws {
        let (v, p) = try view("""
        state hits = 0
        on key(code) { hits += 1 }
        VStack { Text("a").sound("builtin:blip").sound("builtin:hit", trigger: hits) }
        """)
        XCTAssertEqual(p.session.stats.plays, 0)
        let (v2, p2) = try view("""
        state hits = 0
        on key(code) { hits += 1 }
        VStack { Text("a").sound("builtin:hit", trigger: hits) }
        """)
        XCTAssertEqual(p2.session.stats.plays, 0)
        _ = v2.runtime.handle("key", [.string("a")])
        v2.updateNow()
        XCTAssertEqual(p2.session.stats.plays, 1)
        v2.updateNow()
        XCTAssertEqual(p2.session.stats.plays, 1)
        _ = v2.runtime.handle("key", [.string("a")])
        v2.updateNow()
        XCTAssertEqual(p2.session.stats.plays, 2)
        _ = v
    }

    func testSpawnedElementsPlayOnAppearance() throws {
        let (v, p) = try view("""
        state shots: [int] = []
        on key(code) { shots = shots + [count(shots)] }
        VStack { for s in shots key s { Circle().frame(width: 4, height: 4).sound("builtin:laser", voices: 2) } }
        """)
        XCTAssertEqual(p.session.stats.plays, 0)
        for _ in 0..<3 {
            _ = v.runtime.handle("key", [.string("space")])
            v.updateNow()
        }
        XCTAssertEqual(p.session.stats.plays, 3)
        XCTAssertEqual(p.session.activeVoices, 2)
        XCTAssertEqual(p.session.stats.steals, 1)
    }

    func testLoopFollowsPlayingAndPitch() throws {
        let (v, p) = try view("""
        state running = true
        state speed = 1.0
        on key(code) { if code == "a" { running = !running } else { speed = 2 } }
        Rect().frame(width: 40, height: 40).sound("builtin:engine", loop: true, playing: running, pitch: speed).id("car")
        """)
        XCTAssertTrue(p.session.isPlaying(p.emitters.values.first!.key))
        let voice = try XCTUnwrap(p.session.voices.first { $0.active })
        XCTAssertTrue(voice.spatial)
        XCTAssertTrue(voice.loop)
        _ = v.runtime.handle("key", [.string("b")])
        v.updateNow()
        XCTAssertEqual(voice.pitch, 2)
        XCTAssertEqual(voice.player.rate, 2)
        _ = v.runtime.handle("key", [.string("a")])
        v.updateNow()
        pump(p, seconds: 0.2)
        XCTAssertFalse(p.session.isPlaying(p.emitters.values.first!.key))
    }

    func testRemovedEmitterStopsItsLoop() throws {
        let (v, p) = try view("""
        state show = true
        on key(code) { show = false }
        VStack { if show { Rect().frame(width: 20, height: 20).sound("builtin:hum", loop: true) } }
        """)
        XCTAssertEqual(p.session.activeVoices, 1)
        _ = v.runtime.handle("key", [.string("x")])
        v.updateNow()
        XCTAssertTrue(p.emitters.isEmpty)
        pump(p, seconds: 0.2)
        XCTAssertEqual(p.session.activeVoices, 0)
    }

    func testDeclarativeMusicCrossfadesOnChange() throws {
        let (v, p) = try view("""
        state level = 1
        on key(code) { level = 2 }
        VStack { Text("x") }.audio(music: level == 1 ? "builtin:blip" : "builtin:coin", crossfade: 0.5, musicVolume: 0.7)
        """)
        XCTAssertEqual(p.session.currentMusic, "builtin:blip")
        XCTAssertEqual(p.session.settings.music, 0.7, accuracy: 1e-6)
        _ = v.runtime.handle("key", [.string("x")])
        v.updateNow()
        XCTAssertEqual(p.session.currentMusic, "builtin:coin")
        XCTAssertNotNil(p.session.musicFade)
        pump(p, seconds: 0.6)
        XCTAssertNil(p.session.musicFade)
        XCTAssertEqual(p.session.musicVolumes.max() ?? 0, 1, accuracy: 1e-6)
    }

    func testImperativeLibrary() throws {
        let (v, p) = try view("""
        import audio
        state d = 0.0
        state playing = false
        on key(code) {
            if code == "p" { audio.play("builtin:coin", 0.5, -1, 1) }
            if code == "s" { audio.start("eng", "builtin:engine", 0.4) }
            if code == "q" { playing = audio.playing("eng"); d = audio.duration("builtin:coin") ?? 0 }
            if code == "x" { audio.stop("eng", 0) }
            if code == "m" { audio.music("builtin:hum", 0) }
            if code == "v" { audio.volume("master", 0.25) }
            if code == "z" { audio.pause() }
            if code == "r" { audio.resume() }
            if code == "a" { audio.stopAll() }
        }
        Text("\\(d) \\(playing)")
        """)
        func key(_ k: String) {
            _ = v.runtime.handle("key", [.string(k)])
            v.updateNow()
        }
        key("p")
        XCTAssertEqual(p.session.stats.plays, 1)
        key("s")
        XCTAssertTrue(p.session.isPlaying("eng"))
        key("q")
        XCTAssertEqual(v.runtime.value(of: "playing"), .bool(true))
        XCTAssertEqual(v.runtime.value(of: "d")?.asDouble ?? 0, 0.32, accuracy: 0.001)
        key("x")
        XCTAssertFalse(p.session.isPlaying("eng"))
        key("m")
        XCTAssertEqual(p.session.currentMusic, "builtin:hum")
        key("v")
        XCTAssertEqual(p.session.settings.master, 0.25, accuracy: 1e-6)
        key("z")
        XCTAssertTrue(p.session.paused)
        key("r")
        XCTAssertFalse(p.session.paused)
        key("a")
        pump(p, seconds: 0.2)
        XCTAssertEqual(p.session.activeVoices, 0)
    }

    func testUntrustedDocumentsAreLimited() throws {
        LoomAudio.register(name: "app-sound", clip: .mono(name: "app-sound", samples: [Float](repeating: 0.1, count: 4800)))
        defer { LoomAudio.unregister(name: "app-sound") }
        let (v, p) = try view("""
        import audio
        on key(code) { if code == "a" { audio.play("app-sound") } else { audio.play("builtin:blip") } }
        VStack { Text("x") }.audio(music: "builtin:hum", voices: 30)
        """, trust: .untrusted)
        XCTAssertEqual(p.session.currentMusic, "")
        XCTAssertEqual(p.session.settings.maxVoices, 4)
        XCTAssertEqual(p.session.settings.maxVolume, 0.5)
        _ = v.runtime.handle("key", [.string("a")])
        XCTAssertEqual(p.session.stats.plays, 0)
        _ = v.runtime.handle("key", [.string("b")])
        XCTAssertEqual(p.session.stats.plays, 1)
        let (va, pa) = try view("""
        import audio
        on key(code) { audio.play("app-sound") }
        Text("x")
        """, trust: .app)
        _ = va.runtime.handle("key", [.string("a")])
        XCTAssertEqual(pa.session.stats.plays, 1)
    }

    final class Sounds: LoomAudioAssetSource {
        var allowedFlag = true
        let data: [String: Data]
        init(_ data: [String: Data]) { self.data = data }
        var audioAssetScope: String { "scope-1" }
        var audioAllowed: Bool { allowedFlag }
        func audioPayloadData(named name: String) -> Data? { data[name] }
    }

    func testPluginSoundsComeFromTheirSourceOnly() throws {
        let payload = LoomAudioPayload(sampleRate: 24000, channels: 1, frames: 2400, samples: [Float](repeating: 0.2, count: 2400)).encoded()
        let sounds = Sounds(["jump.wav": payload])
        LoomAudio.register(name: "app-sound", clip: .mono(name: "app-sound", samples: [Float](repeating: 0.1, count: 4800)))
        defer { LoomAudio.unregister(name: "app-sound") }
        let (v, p) = try view("""
        import audio
        on key(code) { if code == "j" { audio.play("jump.wav") } else if code == "a" { audio.play("app-sound") } else { audio.play("builtin:blip") } }
        Text("x")
        """, trust: .user, sounds: sounds)
        _ = v.runtime.handle("key", [.string("j")])
        XCTAssertEqual(p.session.stats.plays, 1)
        XCTAssertEqual(LoomAudioLibrary.cached(scope: "scope-1", name: "jump.wav")?.duration ?? 0, 0.1, accuracy: 0.005)
        _ = v.runtime.handle("key", [.string("a")])
        XCTAssertEqual(p.session.stats.plays, 1)
        sounds.allowedFlag = false
        _ = v.runtime.handle("key", [.string("b")])
        XCTAssertEqual(p.session.stats.plays, 1)
        sounds.allowedFlag = true
        _ = v.runtime.handle("key", [.string("b")])
        XCTAssertEqual(p.session.stats.plays, 2)
    }

    func testRejectsMalformedPluginPayloads() throws {
        var bad = LoomAudioPayload(sampleRate: 24000, channels: 1, frames: 100, samples: [Float](repeating: 0.2, count: 100)).encoded()
        bad[20] = 0xff
        bad[21] = 0xff
        bad[22] = 0xc0
        bad[23] = 0x7f
        let sounds = Sounds(["bad.wav": bad, "short.wav": Data([1, 2, 3])])
        let (v, p) = try view("""
        import audio
        on key(code) { audio.play(code) }
        Text("x")
        """, trust: .user, sounds: sounds)
        for k in ["bad.wav", "short.wav", "../x.wav", "missing.wav"] { _ = v.runtime.handle("key", [.string(k)]) }
        XCTAssertEqual(p.session.stats.plays, 0)
    }

    func testMutedHostSilencesEverything() throws {
        LoomAudio.muted = true
        defer { LoomAudio.muted = false }
        let (v, p) = try view("""
        import audio
        on key(code) { audio.play("builtin:blip") }
        Text("x").sound("builtin:hum", loop: true)
        """)
        _ = v.runtime.handle("key", [.string("x")])
        XCTAssertEqual(p.session.stats.plays, 0)
    }

    func testPositional2DFromLayout() throws {
        let (v, p) = try view("""
        HStack(spacing: 0) {
            Rect().frame(width: 20, height: 20).sound("builtin:hum", loop: true, volume: 1)
            Spacer()
            Rect().frame(width: 20, height: 20).sound("builtin:engine", loop: true, volume: 1)
        }.frame(width: 400, height: 400).audio(range: 400)
        """)
        p.tick()
        let voices = p.session.voices.filter { $0.active }
        XCTAssertEqual(voices.count, 2)
        let left = voices.first { $0.clip?.name == "builtin:hum" }!
        let right = voices.first { $0.clip?.name == "builtin:engine" }!
        XCTAssertLessThan(left.player.pan, -0.8)
        XCTAssertGreaterThan(right.player.pan, 0.8)
        _ = v
    }

    func testListenerElement2D() throws {
        let (_, p) = try view("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 20, height: 20).offset(x: 300, y: 0).id("hero")
            Rect().frame(width: 20, height: 20).offset(x: 300, y: 0).sound("builtin:hum", loop: true)
        }.frame(width: 400, height: 400).audio(listener: "hero", range: 300)
        """)
        p.tick()
        let voice = p.session.voices.first { $0.active }!
        XCTAssertEqual(voice.player.pan, 0, accuracy: 0.05)
        XCTAssertEqual(voice.player.volume, 1, accuracy: 0.05)
    }

    func testPhysicsBodiesAreSoundPositionsAndPauseFollowsTheGame() throws {
        Loom2D.install()
        let (v, p) = try view("""
        state paused = false
        on key(code) { paused = !paused }
        Physics(gravity: [0, 0], paused: paused) {
            Circle().frame(width: 20, height: 20).offset(x: 360, y: 190).body(.kinematic).sound("builtin:hum", loop: true).id("ball")
        }.frame(width: 400, height: 400).audio(range: 400)
        """)
        p.tick()
        let physics = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        XCTAssertTrue(physics.spatialContains(v.element(withId: "ball")!))
        let pos = try XCTUnwrap(p.position(of: v.element(withId: "ball")!))
        XCTAssertEqual(pos.x, 370, accuracy: 2)
        XCTAssertGreaterThan(p.session.voices.first { $0.active }!.player.pan, 0.5)
        _ = v.runtime.handle("key", [.string("p")])
        v.updateNow()
        XCTAssertTrue(p.session.paused)
        _ = v.runtime.handle("key", [.string("p")])
        v.updateNow()
        XCTAssertFalse(p.session.paused)
    }

    func testScene3DNodesUseTheEnvironmentAndCameraListener() throws {
        Loom3D.install()
        Loom3D.headless = true
        let (v, p) = try view("""
        Scene3D(camera: .perspective(fov: 50, position: [0, 0, 10], target: [0, 0, 0])) {
            Mesh(.box).position([4, 0, 0]).sound("builtin:hum", loop: true).id("box")
        }.frame(width: 400, height: 300).audio(range: 40, spatial: .hrtf)
        """)
        let scene = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        scene.updateCamera(dt: 0)
        p.tick()
        let voice = try XCTUnwrap(p.session.voices.first { $0.active })
        XCTAssertTrue(voice.is3D)
        XCTAssertEqual((voice.player as? LoomAudioNodePlayer)?.node.renderingAlgorithm, .HRTFHQ)
        XCTAssertEqual(voice.player.position.x, 4, accuracy: 0.01)
        let listener = try XCTUnwrap(scene.spatialListener())
        XCTAssertEqual(listener.position.z, 10, accuracy: 0.01)
        XCTAssertEqual(listener.forward.z, -1, accuracy: 0.01)
        XCTAssertEqual((p.session.graph as? LoomAudioNodeGraph)?.environment?.listenerPosition.z ?? 0, 10, accuracy: 0.01)
        XCTAssertEqual(p.session.settings.range, 40)
    }

    func testDetachClosesTheSession() throws {
        let (v, p) = try view("Text(\"x\").sound(\"builtin:hum\", loop: true)")
        XCTAssertGreaterThan(p.session.voices.count, 0)
        p.detach(v)
        XCTAssertTrue(p.session.closed)
        XCTAssertTrue(p.session.voices.isEmpty)
    }
}

final class AudioGalleryTests: XCTestCase {
    func testAudioGalleryPagesCompileAndHostTheEngine() throws {
        LoomAudioEngine.shared = LoomAudioEngine(offline: true)
        LoomAudio.install()
        Loom2D.install()
        Loom3D.install()
        Loom3D.headless = true
        let pages = LoomGallery.sections.first { $0.title == "Audio" }?.pages ?? []
        XCTAssertEqual(pages.map(\.id), ["audio-effects", "audio-music", "audio-2d", "audio-3d", "audio-pause", "haptics"])
        for page in pages {
            let doc = try LoomCompiler.compile(page.source, prelude: LoomPrelude.telegram)
            let v = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 640, height: 720), trust: .app)
            v.startSources()
            v.updateNow()
            if page.id == "haptics" {
                XCTAssertTrue(doc.functions.contains("haptic.tap"))
                XCTAssertTrue(doc.functions.contains("haptic.pattern"))
                XCTAssertFalse(LoomAudioPlugin.applies(to: doc))
                XCTAssertNil(v.plugin(LoomAudioPlugin.self))
                continue
            }
            XCTAssertTrue(LoomAudioPlugin.applies(to: doc), page.id)
            let p = try XCTUnwrap(v.plugin(LoomAudioPlugin.self), page.id)
            p.tick()
            switch page.id {
            case "audio-music", "audio-pause":
                let deadline = Date().addingTimeInterval(10)
                while p.session.currentMusic.isEmpty && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
                XCTAssertEqual(p.session.currentMusic, "builtin:music1", page.id)
            case "audio-2d":
                XCTAssertTrue(p.session.isPlaying(p.emitters.values.first { $0.loop }?.key ?? "-"), page.id)
                XCTAssertNotNil(p.listenerElement, page.id)
            case "audio-3d":
                XCTAssertTrue(p.session.voices.contains { $0.active && $0.is3D }, page.id)
            default:
                break
            }
            p.detach(v)
        }
    }
}
