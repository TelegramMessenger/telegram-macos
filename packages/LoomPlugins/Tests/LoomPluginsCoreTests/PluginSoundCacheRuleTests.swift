import Foundation
import LoomAudioPayload
import LoomPluginsTestSupport
import XCTest
@testable import LoomPluginsCore

final class PluginSoundCacheRuleTests: XCTestCase {
    private func payload(seconds: Double, rate: Int, channels: Int, seed: Int) -> Data {
        let frames = Int(seconds * Double(rate))
        var samples = [Float](repeating: 0, count: frames * channels)
        for i in 0..<samples.count { samples[i] = Float(sin(Double(i + seed) * 0.01)) * 0.3 }
        return LoomAudioPayload(sampleRate: rate, channels: channels, frames: frames, samples: samples).encoded()
    }

    func testCorruptCacheFilesAreDecodedAgain() throws {
        let dir = try pluginTestDirectory(prefix: "loom-sound-cache-")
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
