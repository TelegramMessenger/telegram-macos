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

    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loom-sound-cache-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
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
        let manifest: [String: Any] = [
            "format": 1, "id": id, "name": "Farm", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.8.0",
            "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "audio", "required": false, "reason": "Play the farm's sounds."]],
            "extensions": [["id": "panel", "point": "settings", "document": "main", "title": "Farm"]],
            "assetHashes": sounds.mapValues { LoomPluginPackage.sha256Hex($0) },
        ]
        var f: [String: Data] = ["documents/main.loom": Data("import audio\non invoke(input) {}\nText(\"farm\")".utf8)]
        f["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
        for (k, v) in sounds { f[k] = v }
        return f
    }

    private func heapBytes() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Int(stats.size_in_use)
    }

    func testInstalledSoundsAreMappedFromTheCacheAndLeaveWithThePlugin() throws {
        let dir = try scratch()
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
        XCTAssertGreaterThan(heapBefore, total * 9 / 10)
        XCTAssertLessThan(heapAfter, 8 << 20)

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

    func testCorruptCacheFilesAreDecodedAgain() throws {
        let dir = try scratch()
        let cache = LoomPluginSoundCache(directory: dir)
        let hash = String(repeating: "a", count: 64)
        let good = payload(seconds: 0.2, rate: 48000, channels: 1, seed: 1)
        let url = try XCTUnwrap(cache.file("org.example.farm", hash: hash))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(good.prefix(good.count - 4)).write(to: url)
        var decodes = 0
        let decode = try XCTUnwrap(cache.decoder(id: "org.example.farm", fallback: { _, _, _ in decodes += 1; return good }))
        XCTAssertEqual(try decode(Data(), "m4a", hash), good)
        XCTAssertEqual(decodes, 1)
        XCTAssertEqual(try decode(Data(), "m4a", hash), good)
        XCTAssertEqual(decodes, 1)
        XCTAssertNil(cache.file("../x", hash: hash))
        XCTAssertNil(cache.file("org.example.farm", hash: "../../etc"))
    }
}
