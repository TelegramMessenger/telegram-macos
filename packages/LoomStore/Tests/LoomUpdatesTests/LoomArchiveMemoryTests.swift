import Foundation
import XCTest
@testable import LoomUpdates

final class LoomArchiveMemoryTests: XCTestCase {
    func testScreenAndSourceNamesKeepSeparateAlphabetsAndBoundaries() {
        let common = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"
        for scalar in (0...127).compactMap(UnicodeScalar.init) {
            let character = Character(scalar)
            let name = "a\(character)b"
            XCTAssertEqual(LoomUpdateFormat.isValidScreenId(name), common.contains(character), "ASCII \(scalar.value)")
            XCTAssertEqual(LoomUpdateFormat.isSafeSourcePath(name), (common + "+/").contains(character), "ASCII \(scalar.value)")
        }
        for name in ["", ".hidden", "é", "a\u{301}", "a\r\nb", "x／y", "a🐈b"] {
            XCTAssertFalse(LoomUpdateFormat.isValidScreenId(name))
            XCTAssertFalse(LoomUpdateFormat.isSafeSourcePath(name))
        }
        for name in ["components", "a..b", "chat.default", "a+b"] {
            XCTAssertFalse(LoomUpdateFormat.isValidScreenId(name))
            XCTAssertTrue(LoomUpdateFormat.isSafeSourcePath(name))
        }
        for path in ["/a", "a/", "a//b", "a/.", "a/../b", "a/.hidden", "a/b/.c"] {
            XCTAssertFalse(LoomUpdateFormat.isSafeSourcePath(path))
        }
        let id = String(repeating: "X", count: 96)
        let path = String(repeating: "A+/", count: 79) + "b.c"
        XCTAssertTrue(LoomUpdateFormat.isValidScreenId(id))
        XCTAssertFalse(LoomUpdateFormat.isValidScreenId(id + "a"))
        XCTAssertTrue(LoomUpdateFormat.isSafeSourcePath(path))
        XCTAssertFalse(LoomUpdateFormat.isSafeSourcePath(path + "z"))
        XCTAssertTrue(LoomUpdateFormat.isValidScreenId("a.default."))
        XCTAssertTrue(LoomUpdateArchive.isAllowedName(id + ".loomb"))
        XCTAssertTrue(LoomUpdateArchive.isAllowedSourceName("sources/" + path))
    }

    func testUpdateHashesKeepLowercaseAndLeadingZeros() {
        XCTAssertEqual(LoomUpdateFormat.sha256(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        let bytes = Data("xabc".utf8).dropFirst()
        XCTAssertEqual(LoomUpdateFormat.sha256(bytes), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testSharedManifestListDownloadAndArchiveChecks() throws {
        let sha = String(repeating: "A", count: 64)
        let entry: [String: Any] = ["id": "chat.row", "sha256": sha, "size": LoomUpdateFormat.maxFile, "added": true]
        let empty: [String: Any] = ["format": "telegram-loom-update-v1", "flavour": "beta", "appBuild": "1", "abi": "a", "revision": 1, "files": [Any]()]
        let manifest = { (lists: [String: Any]) in try LoomUpdateManifest.parse(JSONSerialization.data(withJSONObject: empty.merging(lists) { $1 })) }
        XCTAssertEqual(try manifest(["files": [entry]]).files, [LoomUpdateManifest.File(id: "chat.row", sha256: sha.lowercased(), size: LoomUpdateFormat.maxFile, added: true)])
        XCTAssertEqual(try manifest(["skins": [entry]]).skins.first?.added, false)
        XCTAssertThrowsError(try manifest(["skins": [entry, entry]]))
        XCTAssertThrowsError(try manifest(["files": [entry.merging(["size": LoomUpdateFormat.maxFile + 1]) { $1 }]]))
        XCTAssertThrowsError(try LoomUpdateFormat.integer(["value": true], "value"))
        XCTAssertThrowsError(try LoomUpdateFormat.integer(["value": false], "value"))
        XCTAssertThrowsError(try LoomUpdateFormat.integer(["value": NSNumber(value: true)], "value"))
        XCTAssertEqual(try LoomUpdateFormat.integer(["value": NSNumber(value: 42)], "value"), 42)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-shared-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let jsonURL = root.appendingPathComponent("nested/record.json")
        try LoomUpdateFormat.writeJSON(["sequence": NSNumber(value: 9)], to: jsonURL, createDirectory: true)
        let object = try LoomUpdateFormat.object(try Data(contentsOf: jsonURL), limit: 256)
        XCTAssertEqual(try LoomUpdateFormat.integer(object, "sequence"), 9)

        let fileURL = root.appendingPathComponent("payload.bin")
        let payload = Data("hello-update".utf8)
        try payload.write(to: fileURL)
        XCTAssertEqual(try LoomUpdateFormat.readDownload(fileURL, size: payload.count, limit: payload.count, what: "archive"), payload)
        XCTAssertThrowsError(try LoomUpdateFormat.readDownload(fileURL, size: payload.count + 1, limit: 64, what: "archive"))
        XCTAssertThrowsError(try LoomUpdateFormat.readDownload(fileURL, size: payload.count, limit: payload.count - 1, what: "index"))

        let key = Data(repeating: 3, count: 32)
        let abi = String(repeating: "a", count: 64)
        let config = try XCTUnwrap(LoomUpdateStore.Configuration(flavour: "beta", appBuild: "100", abi: abi, publicKey: key.base64EncodedString(), directory: root, bundles: nil))
        let altRoot = root.appendingPathComponent("sources", isDirectory: true)
        XCTAssertEqual(config.buildDirectory(in: altRoot).path, altRoot.appendingPathComponent("beta/100").path)
        let sig = Data(repeating: 9, count: 64)
        let verify: LoomUpdateStore.Verify = { data, s, k in data == payload && s == sig && k == key }
        XCTAssertNoThrow(try config.verifyArchive(payload, size: payload.count, sha256: LoomUpdateFormat.sha256(payload), signature: sig, verify: verify, what: "archive"))
        XCTAssertThrowsError(try config.verifyArchive(payload, size: payload.count + 1, sha256: LoomUpdateFormat.sha256(payload), signature: sig, verify: verify, what: "sources", plural: true))
        XCTAssertThrowsError(try config.verifyArchive(payload, size: payload.count, sha256: String(repeating: "0", count: 64), signature: sig, verify: verify, what: "archive"))
        XCTAssertThrowsError(try config.verifyArchive(payload, size: payload.count, sha256: LoomUpdateFormat.sha256(payload), signature: Data(repeating: 1, count: 64), verify: verify, what: "archive"))
        XCTAssertEqual(try config.loadSignedArchive(at: fileURL, signature: sig, verify: verify, what: "kept sources'"), payload)
        XCTAssertThrowsError(try config.loadSignedArchive(at: fileURL, signature: Data(repeating: 1, count: 64), verify: verify, what: "kept sources'"))
        XCTAssertNoThrow(try config.verifyTarget(flavour: "beta", appBuild: "100", abi: abi, revision: 5, expectedRevision: 5, what: "update"))
        XCTAssertThrowsError(try config.verifyTarget(flavour: "stable", appBuild: "100", abi: abi, revision: 5, expectedRevision: 5, what: "sources", plural: true))
        XCTAssertThrowsError(try config.verifyTarget(flavour: "beta", appBuild: "100", abi: String(repeating: "b", count: 64), revision: 5, expectedRevision: 5, what: "update"))
        XCTAssertThrowsError(try config.verifyTarget(flavour: "beta", appBuild: "100", abi: abi, revision: 4, expectedRevision: 5, what: "update"))

        let matched = LoomUpdateIndex.Build(flavour: "beta", appBuild: "100", abi: abi, update: nil)
        let wrongABI = LoomUpdateIndex.Build(flavour: "beta", appBuild: "100", abi: String(repeating: "b", count: 64), update: nil)
        XCTAssertEqual(LoomUpdateIndex(sequence: 1, builds: [matched]).matchingBuild(for: config)?.appBuild, "100")
        XCTAssertNil(LoomUpdateIndex(sequence: 1, builds: [wrongABI]).matchingBuild(for: config))
    }
}
