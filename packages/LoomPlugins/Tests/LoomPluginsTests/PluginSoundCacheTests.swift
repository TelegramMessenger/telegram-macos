import Foundation
import LoomAudioPayload
import LoomCompiler
import LoomCompilerXPC
import LoomStore
import XCTest
@testable import LoomPlugins

final class PluginSoundCacheTests: XCTestCase {
    private var compile: LoomPluginPackage.Compile {
        { source, id, modules in try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id) }
    }

    private func payload(seconds: Double, rate: Int, channels: Int, seed: Int) -> Data {
        let frames = Int(seconds * Double(rate))
        var samples = [Float](repeating: 0, count: frames * channels)
        for i in 0..<samples.count { samples[i] = Float(sin(Double(i + seed) * 0.01)) * 0.3 }
        return LoomAudioPayload(sampleRate: rate, channels: channels, frames: frames, samples: samples).encoded()
    }

    private func farm() -> (sounds: [String: Data], payloads: [String: Data]) {
        var shapes: [(String, Double, Int, Int)] = [("farm-music.m4a", 60, 48000, 2), ("farm-music-dusk.m4a", 60, 48000, 2)]
        for i in 0..<11 { shapes.append(("amb-\(i).m4a", 7.3, 48000, 1)) }
        for i in 0..<2 { shapes.append(("thunder-\(i).m4a", 4.8, 24000, 1)) }
        for i in 0..<17 { shapes.append(("sfx-\(i).m4a", 0.8, 44100, 1)) }
        var sounds: [String: Data] = [:]
        var payloads: [String: Data] = [:]
        for (index, shape) in shapes.enumerated() {
            var file = PluginAudioAssetsTests.m4aLike()
            file.append(contentsOf: Array("\(shape.0)".utf8))
            sounds["assets/" + shape.0] = file
            payloads[LoomPluginPackage.sha256Hex(file)] = payload(seconds: shape.1, rate: shape.2, channels: shape.3, seed: index)
        }
        return (sounds, payloads)
    }

    private func files(_ sounds: [String: Data], id: String = "org.example.farm") throws -> [String: Data] {
        var f = try pluginFixtureFiles(id: id, name: "Farm", source: "import audio\non invoke(input) {}\nText(\"farm\")", engine: "1.8.0",
                                       permissions: pluginFixturePermissions(["audio"], reason: "Play the farm's sounds."),
                                       entries: [["id": "panel", "point": "settings", "document": "main", "title": "Farm"]]) {
            $0["assetHashes"] = sounds.mapValues { LoomPluginPackage.sha256Hex($0) }
        }
        for (k, v) in sounds { f[k] = v }
        return f
    }

    private func heapBytes() -> Int {
        #if canImport(Darwin)
        var s = malloc_statistics_t(); malloc_zone_statistics(nil, &s); return Int(s.size_in_use)
        #else
        return 0
        #endif
    }

    func testInstalledSoundsAreMappedFromTheCacheAndLeaveWithThePlugin() throws {
        let dir = try pluginTestDirectory(prefix: "loom-sound-cache-")
        let shapes = farm()
        var decodes = 0
        let saved = LoomPluginPackage.isolatedAudioDecoder
        LoomPluginPackage.isolatedAudioDecoder = { _, _, hash in
            decodes += 1
            guard let payload = shapes.payloads[hash] else { throw LoomPluginError.invalid("unknown") }
            return payload
        }
        defer { LoomPluginPackage.isolatedAudioDecoder = saved }
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let id = "org.example.farm"
        var heapBefore = 0
        var heapAfter = 0
        let total = shapes.payloads.values.reduce(0) { $0 + $1.count }
        do {
            let baseline = heapBytes()
            var heapPackage: LoomPluginPackage? = try LoomPluginPackage(files: files(shapes.sounds), compile: compile, decodeAudio: { _, _, hash in
                guard let payload = shapes.payloads[hash] else { throw LoomPluginError.invalid("unknown") }
                var copy = Data(capacity: payload.count)
                copy.append(payload)
                return copy
            })
            heapBefore = heapBytes() - baseline
            let registry = try LoomPluginRegistry(root: dir, store: { store }, compile: compile)
            try registry.install(registry.prepare(XCTUnwrap(heapPackage)), consent: [])
            heapPackage = nil
            heapAfter = heapBytes() - baseline
            let installed = try registry.package(id)
            XCTAssertEqual(installed.importedSounds.count, shapes.sounds.count)
            for (name, data) in installed.importedSounds {
                let hash = LoomPluginPackage.sha256Hex(try XCTUnwrap(shapes.sounds["assets/" + name]))
                XCTAssertEqual(data, shapes.payloads[hash], name)
            }
            let folder = dir.appendingPathComponent("sound-cache/" + id)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, shapes.sounds.count)
            print("plugin-sound-memory payloads=\(total) heap-before=\(heapBefore) heap-after=\(heapAfter)")
        }
        #if canImport(Darwin)
        XCTAssertGreaterThan(heapBefore, total * 9 / 10)
        XCTAssertLessThan(heapAfter, 8 << 20)
        #endif

        decodes = 0
        let reopened = try LoomPluginRegistry(root: dir, store: { store }, compile: compile)
        let loaded = expectation(description: "loaded")
        reopened.didChange = { if (try? reopened.package(id)) != nil { loaded.fulfill() } }
        wait(for: [loaded], timeout: 30)
        XCTAssertEqual(decodes, 0)
        XCTAssertEqual(try reopened.package(id).importedSounds.count, shapes.sounds.count)

        try reopened.remove(id)
        let removed = expectation(description: "removed")
        func poll() {
            if !FileManager.default.fileExists(atPath: dir.appendingPathComponent("sound-cache/" + id).path) { removed.fulfill(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { poll() }
        }
        poll()
        wait(for: [removed], timeout: 10)
    }
}
