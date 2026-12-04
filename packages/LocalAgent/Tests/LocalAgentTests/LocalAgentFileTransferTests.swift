import XCTest
@testable import LocalAgent

final class LocalAgentFileTransferTests: LocalAgentTestCase {
    private var root: URL!
    private var folder: LocalAgentTransferFolder!
    private let key = Data(repeating: 5, count: 32)
    private let iv = Data(repeating: 6, count: 16)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-transfer-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folder = LocalAgentTransferFolder(url: root.appendingPathComponent(LocalAgentFileTransfer.folderName, isDirectory: true))
    }

    override func tearDownWithError() throws {
        LocalAgentFileTransfer.forgetPeers()
        try? FileManager.default.removeItem(at: root)
    }

    private func bytes(_ count: Int, seed: UInt8 = 3) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { raw in
            for index in 0 ..< count {
                raw[index] = UInt8(truncatingIfNeeded: index &* 13 &+ Int(seed))
            }
        }
        return data
    }

    private func files() -> [String] {
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []
    }

    private func object(_ body: Data) throws -> [String: Any] {
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    func testRoundTripIsEncryptedOnDiskVerifiedAndDeleted() throws {
        let data = bytes(2 * LocalAgentFileTransfer.chunkSize + 11)
        let ref = try XCTUnwrap(folder.write(LocalAgentPayload(data: data)))
        XCTAssertTrue(LocalAgentTransferRef.isValidName(ref.name))
        XCTAssertEqual(LocalAgentTransferRef(ref.json), ref)
        let path = folder.url.appendingPathComponent(ref.name)
        var info = stat()
        XCTAssertEqual(stat(path.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(try folder.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let onDisk = try Data(contentsOf: path)
        XCTAssertEqual(onDisk.count, data.count)
        XCTAssertNotEqual(onDisk.prefix(4096), data.prefix(4096), "decrypted media never lies on disk")
        XCTAssertEqual(try folder.data(ref, limit: LocalAgentTransferRef.maximumBytes).get(), data)
        XCTAssertEqual(files(), [])
        XCTAssertEqual(folder.data(ref, limit: LocalAgentTransferRef.maximumBytes), .failure(.missing))
    }

    func testWrongKeyFailsTheHash() throws {
        let data = bytes(5000)
        let ref = try XCTUnwrap(folder.write(LocalAgentPayload(data: data)))
        let other = LocalAgentTransferRef(name: ref.name, bytes: ref.bytes, sha256: ref.sha256, key: key, iv: iv)
        XCTAssertEqual(folder.data(other, limit: 10_000), .failure(.hashMismatch))
    }

    func testReaderPayloadIsReadInPiecesLikeMediaBox() throws {
        let data = bytes(LocalAgentFileTransfer.chunkSize + 4097)
        var calls = 0
        let payload = LocalAgentPayload(count: data.count, read: { buffer, count, offset in
            calls += 1
            let start = Int(offset)
            let end = min(data.count, start + min(count, 100_000))
            data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), from: start ..< end)
            return end - start
        })
        XCTAssertEqual(payload.data(), data)
        XCTAssertEqual(payload.base64().flatMap { Data(base64Encoded: $0) }, data)
        let ref = try XCTUnwrap(folder.write(payload))
        XCTAssertGreaterThan(calls, 3)
        XCTAssertEqual(try folder.data(ref, limit: data.count).get(), data)
    }

    func testRefsAreValidatedByShapeAndSize() {
        let valid = LocalAgentTransferRef(name: String(repeating: "a", count: 32), bytes: 1, sha256: String(repeating: "b", count: 64), key: key, iv: iv).json
        XCTAssertNotNil(LocalAgentTransferRef(valid))
        func with(_ field: String, _ value: Any?) -> [String: Any] {
            var object = valid
            object[field] = value
            return object
        }
        XCTAssertNil(LocalAgentTransferRef(with("file", "../secret")))
        XCTAssertNil(LocalAgentTransferRef(with("file", "/tmp/" + String(repeating: "a", count: 27))))
        XCTAssertNil(LocalAgentTransferRef(with("bytes", LocalAgentTransferRef.maximumBytes + 1)))
        XCTAssertNil(LocalAgentTransferRef(with("bytes", Int.max)))
        XCTAssertNil(LocalAgentTransferRef(with("bytes", 1e300)))
        XCTAssertNil(LocalAgentTransferRef(with("bytes", false)))
        XCTAssertNil(LocalAgentTransferRef(with("key", nil)), "a ref without a key is a plaintext ref and is refused")
        XCTAssertNil(LocalAgentTransferRef(with("iv", Data(count: 8).base64EncodedString())))
        XCTAssertNil(LocalAgentTransferRef(with("path", "x")))
    }

    func testEncodeUsesFilesOnlyWhenDictatorCanTakeThem() throws {
        let big = bytes(LocalAgentFileTransfer.threshold + 1)
        let small = bytes(100)
        let json: [String: Any] = ["chat": "1", "audio": LocalAgentPayload(data: big), "files": [["name": "a", "data": LocalAgentPayload(data: small)]]]
        XCTAssertTrue(LocalAgentFileTransfer.isValidJSON(json))
        XCTAssertFalse(JSONSerialization.isValidJSONObject(json))

        let old = try XCTUnwrap(LocalAgentFileTransfer.encode(json, folder: nil))
        let oldObject = try object(old.body)
        XCTAssertEqual((oldObject["audio"] as? String).flatMap { Data(base64Encoded: $0) }, big)
        XCTAssertEqual(((oldObject["files"] as? [[String: Any]])?.first?["data"] as? String).flatMap { Data(base64Encoded: $0) }, small)
        XCTAssertEqual(old.materialized.files, [])
        XCTAssertEqual(old.materialized.bytes, big.count + small.count)

        let modern = try XCTUnwrap(LocalAgentFileTransfer.encode(json, folder: folder))
        let modernObject = try object(modern.body)
        let ref = try XCTUnwrap(LocalAgentTransferRef(modernObject["audio"]))
        XCTAssertEqual(modern.materialized.files, [ref.name])
        XCTAssertEqual(((modernObject["files"] as? [[String: Any]])?.first?["data"] as? String).flatMap { Data(base64Encoded: $0) }, small, "small payloads stay inline")
        XCTAssertEqual(try folder.data(ref, limit: big.count).get(), big)

        let plain = try XCTUnwrap(LocalAgentFileTransfer.encode(["text": "hi"], folder: folder))
        XCTAssertEqual(try object(plain.body)["text"] as? String, "hi")
    }

    func testResultFilesAreDeclaredOutsideTheResult() throws {
        let big = bytes(LocalAgentFileTransfer.threshold + 7)
        let json: [String: Any] = ["id": "1", "ok": true, "result": ["name": "clip.mov", "bytes": big.count, "data": LocalAgentPayload(data: big)]]
        let encoded = try XCTUnwrap(LocalAgentFileTransfer.encode(json, folder: folder, declaringUnder: "result"))
        let body = try object(encoded.body)
        let result = try XCTUnwrap(body["result"] as? [String: Any])
        XCTAssertTrue(result["data"] is NSNull, "the result itself carries no reference")
        XCTAssertFalse(LocalAgentFileTransfer.containsReference(result))
        let declaration = try XCTUnwrap((body["transfers"] as? [[String: Any]])?.first)
        XCTAssertEqual(declaration["path"] as? [String], ["data"])
        var fields = declaration
        fields.removeValue(forKey: "path")
        let ref = try XCTUnwrap(LocalAgentTransferRef(fields))
        XCTAssertEqual(encoded.materialized.files, [ref.name])
        XCTAssertEqual(try folder.data(ref, limit: big.count).get(), big)

        let inline = try XCTUnwrap(LocalAgentFileTransfer.encode(json, folder: nil, declaringUnder: "result"))
        let inlineBody = try object(inline.body)
        XCTAssertNil(inlineBody["transfers"])
        XCTAssertEqual(((inlineBody["result"] as? [String: Any])?["data"] as? String).flatMap { Data(base64Encoded: $0) }, big)
    }

    func testIncomingRefsBecomeDataAtTheServiceAndNowhereElse() throws {
        let data = bytes(LocalAgentFileTransfer.threshold * 2)
        let ref = try XCTUnwrap(folder.write(LocalAgentPayload(data: data)))
        let resolved = try LocalAgentFileTransfer.resolveActionParams(["chat": "me", "data": ref.json], folder: folder).get()
        XCTAssertEqual(resolved["data"] as? Data, data)
        XCTAssertFalse(LocalAgentFileTransfer.containsReference(resolved))
        XCTAssertEqual(files(), [])
        XCTAssertNil(LocalAgentFileTransfer.bytes(ref.json), "the dispatcher never opens a ref itself")
        XCTAssertEqual(LocalAgentFileTransfer.bytes(data.base64EncodedString()), data)
        XCTAssertEqual(LocalAgentFileTransfer.bytes(data), data)

        let nested = LocalAgentFileTransfer.resolveActionParams(["chat": "me", "items": [ref.json]], folder: folder)
        XCTAssertEqual(nested.map { _ in true }, .failure(.malformed), "a ref anywhere but data is refused")
        let forged = LocalAgentFileTransfer.resolveActionParams(["data": ["file": ref.name, "sha256": ref.sha256, "bytes": Int.max]], folder: folder)
        XCTAssertEqual(forged.map { _ in true }, .failure(.malformed))

        let event = try XCTUnwrap(folder.write(LocalAgentPayload(data: data)))
        let message = try LocalAgentFileTransfer.resolveEventParams(["text": "", "file": ["name": "a.png", "mime": "image/png", "data": event.json]], folder: folder).get()
        XCTAssertEqual((message["file"] as? [String: Any])?["data"] as? Data, data)
        XCTAssertEqual(LocalAgentFileTransfer.resolveEventParams(["widget": ["file": "x", "sha256": "y"]], folder: folder).map { _ in true }, .failure(.malformed))
    }

    func testUnreadablePayloadLeavesNothingBehind() {
        let broken = LocalAgentPayload(count: LocalAgentFileTransfer.threshold * 2, read: { _, _, _ in -1 })
        XCTAssertNil(LocalAgentFileTransfer.encode(["data": broken], folder: folder))
        XCTAssertNil(LocalAgentFileTransfer.encode(["data": broken], folder: nil))
        XCTAssertEqual(files(), [])
    }

    func testSymlinkAndHardlinkAreRejected() throws {
        let secret = root.appendingPathComponent("secret")
        try Data("secret".utf8).write(to: secret)
        let ref = try XCTUnwrap(folder.write(LocalAgentPayload(data: Data("secret".utf8))))
        XCTAssertEqual(try folder.data(ref, limit: 100).get(), Data("secret".utf8))
        let symlink = LocalAgentTransferRef(name: String(repeating: "a", count: 32), bytes: 6, sha256: ref.sha256, key: ref.key, iv: ref.iv)
        try FileManager.default.createSymbolicLink(atPath: folder.url.appendingPathComponent(symlink.name).path, withDestinationPath: secret.path)
        XCTAssertEqual(folder.data(symlink, limit: 100), .failure(.notPlainFile))
        let hardlink = LocalAgentTransferRef(name: String(repeating: "b", count: 32), bytes: 6, sha256: ref.sha256, key: ref.key, iv: ref.iv)
        XCTAssertEqual(link(secret.path, folder.url.appendingPathComponent(hardlink.name).path), 0)
        XCTAssertEqual(folder.data(hardlink, limit: 100), .failure(.notPlainFile))
        XCTAssertEqual(try Data(contentsOf: secret), Data("secret".utf8))
        XCTAssertEqual(files(), [])
    }

    func testWrongHashAndSizeAreRejected() throws {
        let data = bytes(5000)
        let ref = try XCTUnwrap(folder.write(LocalAgentPayload(data: data)))
        XCTAssertEqual(folder.data(LocalAgentTransferRef(name: ref.name, bytes: ref.bytes, sha256: String(repeating: "f", count: 64), key: ref.key, iv: ref.iv), limit: 10_000), .failure(.hashMismatch))
        XCTAssertEqual(files(), [])
        let second = try XCTUnwrap(folder.write(LocalAgentPayload(data: data)))
        XCTAssertEqual(folder.data(LocalAgentTransferRef(name: second.name, bytes: 4999, sha256: second.sha256, key: second.key, iv: second.iv), limit: 10_000), .failure(.sizeMismatch))
    }

    func testSweepRemovesLeftoversAndFutureFiles() throws {
        let fresh = try XCTUnwrap(folder.write(LocalAgentPayload(data: Data("fresh".utf8))))
        let stale = try XCTUnwrap(folder.write(LocalAgentPayload(data: Data("stale".utf8))))
        let future = try XCTUnwrap(folder.write(LocalAgentPayload(data: Data("future".utf8))))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-LocalAgentFileTransfer.maxAge - 60)], ofItemAtPath: folder.url.appendingPathComponent(stale.name).path)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: folder.url.appendingPathComponent(future.name).path)
        try Data("x".utf8).write(to: folder.url.appendingPathComponent("stray"))
        XCTAssertEqual(folder.sweep(), 3)
        XCTAssertEqual(files(), [fresh.name])
        XCTAssertLessThanOrEqual(LocalAgentFileTransfer.maxAge, 8 * 60)
    }

    func testOnlyAPeerThatSaidSoGetsFiles() {
        let modern = LocalAgentPeerIdentity(pid: 101, version: 1)
        let restarted = LocalAgentPeerIdentity(pid: 101, version: 2)
        XCTAssertFalse(LocalAgentFileTransfer.accepts(peer: modern))
        LocalAgentFileTransfer.note(peer: modern, features: ["groups", LocalAgentFileTransfer.feature])
        XCTAssertTrue(LocalAgentFileTransfer.accepts(peer: modern))
        XCTAssertFalse(LocalAgentFileTransfer.accepts(peer: restarted), "a relaunched Dictator has to say it again")
        XCTAssertFalse(LocalAgentFileTransfer.accepts(peer: nil))
        LocalAgentFileTransfer.note(peer: modern, features: ["groups", "file_transfer"])
        XCTAssertFalse(LocalAgentFileTransfer.accepts(peer: modern), "a Dictator of the plaintext version gets inline data")
        XCTAssertEqual(LocalAgentFileTransfer.feature, "file_transfer2")
        XCTAssertTrue(LocalAgentClient.features.contains(LocalAgentFileTransfer.feature))
    }
}
