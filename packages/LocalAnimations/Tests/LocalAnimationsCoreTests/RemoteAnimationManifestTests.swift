import XCTest
import LocalAnimationsCore

final class RemoteAnimationManifestTests: XCTestCase {
    private func manifest(_ changes: [String: Any] = [:]) throws -> RemoteAnimationManifest {
        var entry: [String: Any] = ["name": "duck", "sha256": String(repeating: "a1", count: 32), "size": 10, "remote": true, "messageId": 7]
        entry.merge(changes) { $1 }
        let object: [String: Any] = ["version": 1, "channelId": 1, "username": "channel", "entries": [entry]]
        return try JSONDecoder().decode(RemoteAnimationManifest.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func testTheShippedManifestRoundTripsByteForByte() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: package.appendingPathComponent("Sources/LocalAnimations/Resources/remote_animations.json"))
        let manifest = try JSONDecoder().decode(RemoteAnimationManifest.self, from: bytes)
        XCTAssertEqual(manifest.formatted, bytes)
        XCTAssertEqual(Set(manifest.entries.map { $0.fileName }).count, manifest.entries.count)
    }

    func testAnOmittedExtensionMeansTgs() throws {
        let manifest = try self.manifest()
        XCTAssertEqual(manifest.entries.first?.fileName, "duck.tgs")
        XCTAssertFalse(String(decoding: manifest.formatted, as: UTF8.self).contains("\"ext\""))
        XCTAssertEqual(try JSONDecoder().decode(RemoteAnimationManifest.self, from: JSONEncoder().encode(manifest)), manifest)
    }

    func testOtherExtensionsSurviveEncoding() throws {
        let manifest = try self.manifest(["ext": "png"])
        XCTAssertEqual(manifest.entries.first?.fileName, "duck.png")
        for data in [manifest.formatted, try JSONEncoder().encode(manifest)] {
            XCTAssertEqual(try JSONDecoder().decode(RemoteAnimationManifest.self, from: data), manifest)
        }
    }

    func testFormattingEscapesNames() throws {
        let manifest = try self.manifest(["name": "a \"b\" \\ ж 😀\n"])
        XCTAssertEqual(try JSONDecoder().decode(RemoteAnimationManifest.self, from: manifest.formatted), manifest)
    }
}
