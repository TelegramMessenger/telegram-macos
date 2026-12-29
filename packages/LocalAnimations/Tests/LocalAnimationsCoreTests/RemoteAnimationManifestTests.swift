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
        XCTAssertFalse(manifest.downloads.isEmpty)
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

    func testOnlyValidRemoteEntriesAreDownloaded() throws {
        XCTAssertEqual(try self.manifest(["size": RemoteAnimationManifest.maximumSize]).downloads.count, 1)
        let invalid: [[String: Any]] = [
            ["remote": false], ["messageId": 0], ["size": 0], ["size": RemoteAnimationManifest.maximumSize + 1],
            ["sha256": String(repeating: "a", count: 63)], ["sha256": String(repeating: "A", count: 64)],
            ["ext": ""], ["ext": "../x"], ["ext": "toolongext"],
        ]
        for change in invalid {
            XCTAssertTrue(try self.manifest(change).downloads.isEmpty, "\(change)")
        }
    }

    func testLastValidEntryWinsForTheSameFile() throws {
        var manifest = try self.manifest()
        manifest.entries += try self.manifest(["messageId": 8]).entries
        manifest.entries += try self.manifest(["messageId": 9, "remote": false]).entries
        XCTAssertEqual(manifest.downloads["duck.tgs"]?.messageId, 8)
    }

    func testNothingIsDownloadedWithoutAChannel() throws {
        var manifest = try self.manifest()
        manifest.channelId = 0
        XCTAssertTrue(manifest.downloads.isEmpty)
        manifest.channelId = 1
        manifest.username = ""
        XCTAssertTrue(manifest.downloads.isEmpty)
    }
}
