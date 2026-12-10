import AppKit
import Foundation
import LoomAudio
import LoomAudioPayload
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginAudioAssetsTests: XCTestCase {
    private typealias JSON = [String: Any]

    private let source = """
    import audio
    state hits = 0
    on invoke(input) {}
    VStack {
        Button("Jump") { audio.play("jump.wav") }
        Rect().frame(width: 20, height: 20).sound("loop", loop: true, volume: 0.5)
    }.audio(music: "theme.m4a").frame(width: 200, height: 120)
    """

    private func manifest(hashes: [String: String]? = nil, permissions: [JSON] = [["id": "audio", "required": false, "reason": "Play the game's sounds."]]) throws -> Data {
        var m: JSON = [
            "format": 1,
            "id": "org.example.sounds",
            "name": "Sounds Test",
            "version": "1.0.0",
            "author": "Tests",
            "minimumEngineVersion": "1.0.0",
            "documents": ["main": "documents/main.loom"],
            "permissions": permissions,
            "extensions": [["id": "panel", "point": "settings", "document": "main", "title": "Sounds"]]
        ]
        if let hashes { m["assetHashes"] = hashes }
        return try JSONSerialization.data(withJSONObject: m, options: .sortedKeys)
    }

    static func wav(frames: Int = 4410, rate: Int = 44100, channels: Int = 1) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = frames * channels * 2
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + bytes)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(UInt16(channels)); u32(UInt32(rate)); u32(UInt32(rate * channels * 2)); u16(UInt16(channels * 2)); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(bytes))
        for i in 0..<frames * channels { u16(UInt16(bitPattern: Int16(sin(Double(i / channels) * 0.06) * 8000))) }
        return d
    }

    static func m4aLike() -> Data {
        var d = Data([0, 0, 0, 0x18])
        d.append(contentsOf: Array("ftypM4A ".utf8))
        d.append(Data(count: 64))
        return d
    }

    private func payload(seconds: Double = 0.1) -> Data {
        let frames = Int(seconds * 48000)
        return LoomAudioPayload(sampleRate: 48000, channels: 1, frames: frames, samples: (0..<frames).map { Float(sin(Double($0) * 0.05)) * 0.3 }).encoded()
    }

    private func files(permissions: [JSON]? = nil, sounds: [String: Data]? = nil, hashed: Bool = true, source: String? = nil) throws -> [String: Data] {
        let sounds = sounds ?? ["assets/jump.wav": Self.wav(), "assets/loop.caf": Self.cafLike(), "assets/theme.m4a": Self.m4aLike()]
        let hashes = hashed ? sounds.mapValues { LoomPluginPackage.sha256Hex($0) } : nil
        var f: [String: Data] = ["documents/main.loom": Data((source ?? self.source).utf8)]
        f["plugin.json"] = try permissions.map { try manifest(hashes: hashes, permissions: $0) } ?? manifest(hashes: hashes)
        for (k, v) in sounds { f[k] = v }
        return f
    }

    static func cafLike() -> Data {
        var d = Data("caff".utf8)
        d.append(contentsOf: [0, 1, 0, 0])
        d.append(Data(count: 64))
        return d
    }

    private var compile: LoomPluginPackage.Compile {
        { source, id, modules in try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id) }
    }

    func testAllowedPathsAcceptOnlyAudioContainersUnderAssets() {
        for path in ["assets/a.wav", "assets/b.caf", "assets/c.m4a", "assets/d.aac"] { XCTAssertTrue(LoomPluginPackage.allowedPath(path), path) }
        for path in ["assets/a.mp3", "assets/a.aiff", "assets/a.flac", "documents/a.wav", "a.wav", "l10n/a.wav", "assets/../a.wav"] {
            XCTAssertFalse(LoomPluginPackage.allowedPath(path), path)
        }
    }

    func testSoundsAreDecodedOnlyThroughTheDecoderAndValidated() throws {
        var calls: [(String, String)] = []
        let p = payload()
        let pkg = try LoomPluginPackage(files: files(), compile: compile, decodeAudio: { data, ext, hash in
            calls.append((ext, hash))
            XCTAssertEqual(LoomPluginPackage.sha256Hex(data), hash)
            return p
        })
        XCTAssertEqual(Set(calls.map(\.0)), ["wav", "caf", "m4a"])
        XCTAssertEqual(Set(pkg.importedSounds.keys), ["jump.wav", "loop.caf", "theme.m4a"])
        XCTAssertEqual(pkg.importedSounds["jump.wav"], p)

        let saved = LoomPluginPackage.isolatedAudioDecoder
        LoomPluginPackage.isolatedAudioDecoder = nil
        defer { LoomPluginPackage.isolatedAudioDecoder = saved }
        XCTAssertThrowsError(try LoomPluginPackage(files: files(), compile: compile)) { error in
            guard case LoomPluginError.unavailable = error else { return XCTFail("\(error)") }
        }
    }

    func testRejectsUndeclaredUnhashedSpoofedAndExecutableSounds() throws {
        let never: LoomPluginPackage.DecodeAudio = { _, _, _ in
            XCTFail("rejected sounds must not reach the decoder")
            return Data()
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: files(permissions: []), compile: compile, decodeAudio: never)) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("Declare audio to bundle sounds"))
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: files(hashed: false), compile: compile, decodeAudio: never)) {
            XCTAssertEqual($0 as? LoomPluginError, .invalid("Sound assets/jump.wav requires an integrity hash"))
        }
        for (path, bytes) in [("assets/jump.caf", Self.wav()), ("assets/jump.wav", Self.m4aLike()), ("assets/jump.aac", Data([0xcf, 0xfa, 0xed, 0xfe]) + Data(count: 32)),
                              ("assets/jump.wav", Data("#!/bin/sh\necho hi\n".utf8)), ("assets/jump.m4a", Data([0, 0, 0, 0x14]) + Data("ftypqt  ".utf8) + Data(count: 16))] {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(sounds: [path: bytes]), compile: compile, decodeAudio: never), path) { error in
                guard case LoomPluginError.invalid = error else { return XCTFail("\(path): \(error)") }
            }
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: files(sounds: ["assets/jump.wav": Data()]), compile: compile, decodeAudio: never))
        let big = Self.wav(frames: LoomPluginPackage.maxAudioAssetBytes / 2 + 10)
        XCTAssertThrowsError(try LoomPluginPackage(files: files(sounds: ["assets/jump.wav": big]), compile: compile, decodeAudio: never)) { error in
            guard case LoomPluginError.budget = error else { return XCTFail("\(error)") }
        }
        var many: [String: Data] = [:]
        for i in 0...LoomPluginBudget.initial.audioAssets { many["assets/s\(i).wav"] = Self.wav(frames: 16 + i) }
        XCTAssertThrowsError(try LoomPluginPackage(files: files(sounds: many, source: "on invoke(input) {}\nText(\"a\")"), compile: compile, decodeAudio: never)) { error in
            guard case LoomPluginError.budget = error else { return XCTFail("\(error)") }
        }
    }

    func testEngineOneEightDoublesTheSoundBudget() throws {
        let decode: LoomPluginPackage.DecodeAudio = { _, _, _ in self.payload(seconds: 0.01) }
        var many: [String: Data] = [:]
        for i in 0..<(LoomPluginBudget.initial.audioAssets + 8) { many["assets/s\(i).wav"] = Self.wav(frames: 16 + i) }
        let old = try files(sounds: many, source: "on invoke(input) {}\nText(\"a\")")
        XCTAssertThrowsError(try LoomPluginPackage(files: old, compile: compile, decodeAudio: decode)) { error in
            XCTAssertTrue(error.localizedDescription.contains("\"minimumEngineVersion\": \"1.8.0\""), error.localizedDescription)
        }
        var current = old
        current["plugin.json"] = Data(String(decoding: old["plugin.json"]!, as: UTF8.self).replacingOccurrences(of: "\"minimumEngineVersion\":\"1.0.0\"", with: "\"minimumEngineVersion\":\"1.8.0\"").utf8)
        let package = try LoomPluginPackage(files: current, compile: compile, decodeAudio: decode)
        XCTAssertEqual(package.importedSounds.count, LoomPluginBudget.initial.audioAssets + 8)
        XCTAssertEqual(LoomPluginEngine.required(package), LoomPluginEngine.characters)
        XCTAssertEqual(LoomPluginBudget.doubled.audioAssets, 64)
        XCTAssertEqual(LoomPluginBudget.doubled.audioBytes, 12 << 20)
        XCTAssertEqual(LoomPluginBudget.doubled.decodedAudioBytes, 96 << 20)
        for i in 0...LoomPluginBudget.doubled.audioAssets { many["assets/s\(i).wav"] = Self.wav(frames: 16 + i) }
        var tooMany = try files(sounds: many, source: "on invoke(input) {}\nText(\"a\")")
        tooMany["plugin.json"] = Data(String(decoding: tooMany["plugin.json"]!, as: UTF8.self).replacingOccurrences(of: "\"minimumEngineVersion\":\"1.0.0\"", with: "\"minimumEngineVersion\":\"1.8.0\"").utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: tooMany, compile: compile, decodeAudio: decode)) { error in
            guard case LoomPluginError.budget = error else { return XCTFail("\(error)") }
            XCTAssertFalse(error.localizedDescription.contains("minimumEngineVersion"), error.localizedDescription)
        }
    }

    func testDecoderRepliesAreRevalidatedInTheApp() throws {
        let good = payload()
        var nan = good
        nan.replaceSubrange(20..<24, with: withUnsafeBytes(of: Float.nan.bitPattern) { Data($0) })
        let long = LoomAudioPayload(sampleRate: 8000, channels: 1, frames: 8000 * 61, samples: [Float](repeating: 0, count: 8000 * 61)).encoded()
        for (reply, expectBudget) in [(Data([1, 2, 3]), false), (good.prefix(good.count - 1), false), (good + Data([0]), false), (nan, false), (long, true)] {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(), compile: compile, decodeAudio: { _, _, _ in reply })) { error in
                switch error {
                case LoomPluginError.budget: XCTAssertTrue(expectBudget)
                case LoomPluginError.invalid: XCTAssertFalse(expectBudget)
                default: XCTFail("\(error)")
                }
            }
        }
        struct Failure: Error {}
        XCTAssertThrowsError(try LoomPluginPackage(files: files(), compile: compile, decodeAudio: { _, _, _ in throw Failure() })) {
            XCTAssertEqual($0 as? LoomPluginError, .invalid("Sound assets/jump.wav could not be decoded"))
        }
    }

    func testDocumentsUsingAudioNeedTheGrant() throws {
        for src in ["import audio\non invoke(input) {}\nButton(\"a\") { audio.play(\"builtin:coin\") }",
                    "on invoke(input) {}\nText(\"a\").sound(\"builtin:coin\")",
                    "on invoke(input) {}\nText(\"a\").audio(music: \"builtin:music1\")"] {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(permissions: [], sounds: [:], source: src), compile: compile), src) {
                XCTAssertEqual($0 as? LoomPluginError, .denied("Declare audio to play sounds"))
            }
            XCTAssertNoThrow(try LoomPluginPackage(files: files(sounds: [:], source: src), compile: compile), src)
        }
    }

    func testRiskReviewListsTheAudioGrant() throws {
        let p = payload()
        let package = try LoomPluginPackage(files: files(), compile: compile, decodeAudio: { _, _, _ in p })
        let done = expectation(description: "review")
        LoomPluginReview.analyze(package) { review in
            XCTAssertFalse(review.unused.contains("audio"))
            XCTAssertEqual(review.assessment(for: ["audio"]).findings.first { $0.key == "Audio" }?.severity, .low)
            XCTAssertFalse(review.assessment(for: []).findings.contains { $0.key == "Audio" })
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testSoundSourceResolvesNamesAndStemsOnlyWhileAllowed() {
        var allowed = true
        let a = payload(), b = payload(seconds: 0.2)
        let sounds = LoomPluginSounds(scope: "digest", sounds: ["jump.wav": a, "hit.wav": b, "hit.caf": a]) { allowed }
        XCTAssertEqual(sounds.audioAssetScope, "digest")
        XCTAssertEqual(sounds.audioPayloadData(named: "jump.wav"), a)
        XCTAssertEqual(sounds.audioPayloadData(named: "assets/jump.wav"), a)
        XCTAssertEqual(sounds.audioPayloadData(named: "jump"), a)
        XCTAssertEqual(sounds.audioPayloadData(named: "hit.caf"), a)
        XCTAssertNil(sounds.audioPayloadData(named: "hit"))
        XCTAssertNil(sounds.audioPayloadData(named: "../jump.wav"))
        XCTAssertNil(sounds.audioPayloadData(named: "missing.wav"))
        allowed = false
        XCTAssertFalse(sounds.audioAllowed)
        XCTAssertNil(sounds.audioPayloadData(named: "jump.wav"))
    }

    func testRuntimeViewPlaysPackageSoundsOnlyWhileGranted() throws {
        let previous = LoomAudioEngine.shared
        let engine = LoomAudioEngine(offline: true)
        LoomAudioEngine.shared = engine
        defer { LoomAudioEngine.shared = previous }
        LoomAudio.install()
        let p = payload()
        let saved = LoomPluginPackage.isolatedAudioDecoder
        LoomPluginPackage.isolatedAudioDecoder = { _, _, _ in p }
        defer { LoomPluginPackage.isolatedAudioDecoder = saved }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-audio-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let src = "import audio\nstate n = 0\non invoke(input) {}\nButton(\"a\") { audio.play(\"jump\") }.id(\"b\")"
        let package = try LoomPluginPackage(files: files(sounds: ["assets/jump.wav": Self.wav()], source: src), compile: compile)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: dir, store: { store }, compile: compile)
        try registry.install(registry.prepare(package), consent: [])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.setAvailable(true)
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 320, height: 200)))
        let audio = try XCTUnwrap(view.plugin(LoomAudioPlugin.self))
        XCTAssertNotNil(view.sounds)
        XCTAssertFalse(view.sounds?.audioAllowed ?? true)
        audio.perform("audio.play", [.string("jump")])
        XCTAssertEqual(audio.session.stats.plays, 0)
        try runtime.grantFromSettings("audio", record: XCTUnwrap(registry.record(package.manifest.id)))
        XCTAssertTrue(view.sounds?.audioAllowed ?? false)
        audio.perform("audio.play", [.string("jump")])
        XCTAssertEqual(audio.session.stats.plays, 1)
        audio.perform("audio.play", [.string("builtin:coin")])
        XCTAssertEqual(audio.session.stats.plays, 2)
    }
}
