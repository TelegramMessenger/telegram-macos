import CryptoKit
import XCTest
@testable import HarnessCore

final class FileTransferTests: XCTestCase {
    private var root: URL!
    private var transfer: FileTransfer!
    private let key = Data(repeating: 7, count: 32)
    private let iv = Data(repeating: 9, count: 16)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("transfer-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        transfer = FileTransfer(directory: root.appendingPathComponent(FileTransfer.folderName, isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func bytes(_ count: Int, seed: UInt8 = 7) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { raw in
            for index in 0 ..< count {
                raw[index] = UInt8(truncatingIfNeeded: index &* 31 &+ Int(seed))
            }
        }
        return data
    }

    private func files() -> [String] {
        return (try? FileManager.default.contentsOfDirectory(atPath: transfer.directory.path)) ?? []
    }

    private func ref(_ name: String, bytes: Int, sha256: String = String(repeating: "a", count: 64)) -> TransferRef {
        return TransferRef(name: name, bytes: bytes, sha256: sha256, key: key, iv: iv)
    }

    func testRoundTripIsEncryptedOnDiskVerifiedAndDeleted() throws {
        let data = bytes(3 * FileTransfer.chunkSize + 17)
        let ref = try XCTUnwrap(transfer.write(data))
        XCTAssertTrue(TransferRef.isValidName(ref.name))
        XCTAssertEqual(ref.bytes, data.count)
        XCTAssertEqual(ref.key.count, 32)
        XCTAssertEqual(ref.iv.count, 16)
        let path = transfer.directory.appendingPathComponent(ref.name)
        var info = stat()
        XCTAssertEqual(stat(path.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(stat(transfer.directory.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
        XCTAssertEqual(try transfer.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let onDisk = try Data(contentsOf: path)
        XCTAssertEqual(onDisk.count, data.count)
        XCTAssertNotEqual(onDisk.prefix(4096), data.prefix(4096), "the file on disk is not the plaintext")
        XCTAssertEqual(TransferRef(ref.json), ref)
        XCTAssertEqual(try transfer.data(ref).get(), data)
        XCTAssertEqual(files(), [], "a transfer file is used once")
        XCTAssertNotNil(transfer.data(ref).failureText)
    }

    func testWrongKeyFailsTheHash() throws {
        let data = bytes(5000)
        let written = try XCTUnwrap(transfer.write(data))
        let other = TransferRef(name: written.name, bytes: written.bytes, sha256: written.sha256, key: key, iv: iv)
        XCTAssertEqual(transfer.data(other).failureText, "the transferred file didn't arrive intact")
        XCTAssertEqual(files(), [])
    }

    func testBase64IsWrittenInChunksAndReadBackAsBase64() throws {
        let data = bytes(2 * FileTransfer.chunkSize + 5)
        let ref = try XCTUnwrap(transfer.write(base64: data.base64EncodedString()))
        XCTAssertEqual(ref.bytes, data.count)
        let encoded = try transfer.base64(ref).get()
        XCTAssertEqual(Data(base64Encoded: encoded), data)
        XCTAssertNil(transfer.write(base64: "not base64 at all!"))
        XCTAssertEqual(files(), [])
    }

    func testRefsAreValidatedByShapeAndSize() throws {
        let valid = ref(String(repeating: "a", count: 32), bytes: 1).json
        XCTAssertNotNil(TransferRef(valid))
        func with(_ key: String, _ value: Any?) -> [String: Any] {
            var object = valid
            object[key] = value
            return object
        }
        XCTAssertNil(TransferRef(with("file", "../etc/passwd")))
        XCTAssertNil(TransferRef(with("file", String(repeating: "a", count: 31) + "/")))
        XCTAssertNil(TransferRef(with("file", String(repeating: "A", count: 32))))
        XCTAssertNil(TransferRef(with("bytes", -1)))
        XCTAssertNil(TransferRef(with("bytes", FileTransfer.maximumBytes + 1)))
        XCTAssertNil(TransferRef(with("bytes", Int.max)), "a huge size is refused, never computed with")
        XCTAssertNil(TransferRef(with("bytes", 1e300)))
        XCTAssertNil(TransferRef(with("bytes", true)))
        XCTAssertNil(TransferRef(with("sha256", "x")))
        XCTAssertNil(TransferRef(with("key", Data(count: 16).base64EncodedString())))
        XCTAssertNil(TransferRef(with("iv", nil)), "a plaintext ref from the first version is not accepted")
        XCTAssertNil(TransferRef(with("path", "/etc/passwd")))
        XCTAssertNotNil(FileTransfer.payload(with("bytes", Int.max), transfer: transfer).failureText)
    }

    func testSymlinkAndHardlinkAreRejectedAndTheTargetIsKept() throws {
        let secret = root.appendingPathComponent("secret.txt")
        let content = Data("private key".utf8)
        try content.write(to: secret)
        _ = transfer.write(Data())
        let digest = FileTransfer.hex(SHA256.hash(data: content))
        let symlinkName = String(repeating: "b", count: 32)
        try FileManager.default.createSymbolicLink(atPath: transfer.directory.appendingPathComponent(symlinkName).path, withDestinationPath: secret.path)
        XCTAssertEqual(transfer.data(ref(symlinkName, bytes: content.count, sha256: digest)).failureText, "the transferred file is not a plain file")
        let hardlinkName = String(repeating: "c", count: 32)
        XCTAssertEqual(link(secret.path, transfer.directory.appendingPathComponent(hardlinkName).path), 0)
        XCTAssertEqual(transfer.data(ref(hardlinkName, bytes: content.count, sha256: digest)).failureText, "the transferred file is not a plain file")
        XCTAssertEqual(try Data(contentsOf: secret), content)
        XCTAssertFalse(files().contains(symlinkName))
        XCTAssertFalse(files().contains(hardlinkName))
    }

    func testFolderThatIsASymlinkIsRefused() throws {
        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: transfer.directory.path, withDestinationPath: elsewhere.path)
        XCTAssertNil(transfer.write(Data("x".utf8)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [])
    }

    func testWrongHashOrSizeFailsAndDeletesTheFile() throws {
        let data = bytes(1000)
        let written = try XCTUnwrap(transfer.write(data))
        let forged = TransferRef(name: written.name, bytes: written.bytes, sha256: String(repeating: "0", count: 64), key: written.key, iv: written.iv)
        XCTAssertEqual(transfer.data(forged).failureText, "the transferred file didn't arrive intact")
        XCTAssertEqual(files(), [])
        let second = try XCTUnwrap(transfer.write(data))
        XCTAssertEqual(transfer.data(TransferRef(name: second.name, bytes: 999, sha256: second.sha256, key: second.key, iv: second.iv)).failureText, "the transferred file has the wrong size")
        let third = try XCTUnwrap(transfer.write(data))
        XCTAssertNotNil(transfer.data(third, limit: 999).failureText, "a file over the cap is refused before it is read")
        XCTAssertEqual(files(), [])
    }

    func testSweepRemovesLeftoversAndFutureFiles() throws {
        let fresh = try XCTUnwrap(transfer.write(Data("fresh".utf8)))
        let stale = try XCTUnwrap(transfer.write(Data("stale".utf8)))
        let future = try XCTUnwrap(transfer.write(Data("future".utf8)))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-FileTransfer.maxAge - 60)], ofItemAtPath: transfer.directory.appendingPathComponent(stale.name).path)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: transfer.directory.appendingPathComponent(future.name).path)
        try Data("junk".utf8).write(to: transfer.directory.appendingPathComponent("junk.tmp"))
        XCTAssertEqual(transfer.sweep(), 3)
        XCTAssertEqual(files(), [fresh.name])
        XCTAssertEqual(try transfer.data(fresh).get(), Data("fresh".utf8))
        XCTAssertLessThanOrEqual(FileTransfer.maxAge, 8 * 60)
    }

    func testPayloadAcceptsInlineBase64AndRefs() throws {
        let data = bytes(5000)
        XCTAssertEqual(try FileTransfer.payload(data.base64EncodedString(), transfer: nil).get(), data)
        XCTAssertEqual(try FileTransfer.payload(nil, transfer: transfer).get(), nil)
        XCTAssertNotNil(FileTransfer.payload("%%%", transfer: transfer).failureText)
        let written = try XCTUnwrap(transfer.write(data))
        XCTAssertNotNil(FileTransfer.payload(written.json, transfer: nil).failureText, "a ref needs a transfer folder")
        XCTAssertEqual(try FileTransfer.payload(written.json, transfer: transfer).get(), data)
    }

    func testUploadsTakeTransferredFilesAndCheckTheTotalFirst() throws {
        let data = bytes(400 * 1024)
        let written = try XCTUnwrap(transfer.write(data))
        let parsed = try UploadStore.parse([["name": "a.bin", "mime_type": "application/octet-stream", "data": written.json], ["name": "b.txt", "mime_type": "text/plain", "data": Data("hi".utf8).base64EncodedString()]], transfer: transfer).get()
        XCTAssertEqual(parsed.map(\.data), [data, Data("hi".utf8)])
        let thirty = 30 * 1024 * 1024
        let unread = try XCTUnwrap(transfer.write(Data("kept".utf8)))
        let first = ref(unread.name, bytes: thirty)
        let second = ref(String(repeating: "d", count: 32), bytes: thirty)
        XCTAssertEqual(UploadStore.parse([["name": "big", "data": second.json], ["name": "big2", "data": first.json]], transfer: transfer).failureText.map { $0.contains("at most 40 MB") || $0.contains("transferred file") }, true)
        XCTAssertNotNil(UploadStore.parse([["name": "huge", "data": ref(String(repeating: "e", count: 32), bytes: 1).json.merging(["bytes": Int.max]) { $1 }]], transfer: transfer).failureText)
    }

    func testDeclarationsAreStrict() throws {
        let good = ref(String(repeating: "a", count: 32), bytes: 10).json.merging(["path": ["data"]]) { $1 }
        XCTAssertEqual(try TransferDeclaration.parse([good]).get().first?.path, [.key("data")])
        XCTAssertNotNil(TransferDeclaration.parse([]).failureText)
        XCTAssertNotNil(TransferDeclaration.parse(good).failureText)
        XCTAssertNotNil(TransferDeclaration.parse([good.merging(["path": []]) { $1 }]).failureText)
        XCTAssertNotNil(TransferDeclaration.parse([good.merging(["path": [true]]) { $1 }]).failureText)
        XCTAssertNotNil(TransferDeclaration.parse([good.merging(["path": [-1]]) { $1 }]).failureText)
        XCTAssertNotNil(TransferDeclaration.parse([good.merging(["extra": 1]) { $1 }]).failureText)
        XCTAssertNotNil(TransferDeclaration.parse([good, good]).failureText)
        let big = ref(String(repeating: "b", count: 32), bytes: 30 * 1024 * 1024).json
        XCTAssertNotNil(TransferDeclaration.parse([big.merging(["path": ["a"]]) { $1 }, ref(String(repeating: "c", count: 32), bytes: 30 * 1024 * 1024).json.merging(["path": ["b"]]) { $1 }]).failureText, "the total of a result is capped before anything is read")
    }

    func testResultRefsBecomeBase64OnlyWhereDeclared() throws {
        let data = bytes(FileTransfer.threshold + 3)
        let written = try XCTUnwrap(transfer.write(data))
        let declarations = try TransferDeclaration.parse([written.json.merging(["path": ["data"]]) { $1 }]).get()
        let json = try transfer.resolveResult(["name": "clip.mov", "bytes": data.count, "data": NSNull()], declarations: declarations).get()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertEqual(object["name"] as? String, "clip.mov")
        XCTAssertEqual((object["data"] as? String).flatMap { Data(base64Encoded: $0) }, data)
        XCTAssertEqual(files(), [])

        let other = try XCTUnwrap(transfer.write(data))
        let misplaced = try TransferDeclaration.parse([other.json.merging(["path": ["name"]]) { $1 }]).get()
        XCTAssertNotNil(transfer.resolveResult(["name": "clip.mov"], declarations: misplaced).failureText, "a declaration must point at a null slot")
        XCTAssertEqual(files(), [])
    }

    private func takeRequest(_ broker: ActionBroker, features: Set<String>) -> ActionRequest? {
        for _ in 0 ..< 40 {
            if let request = broker.next(wait: 0.05, features: features) {
                return request
            }
        }
        return nil
    }

    private func sendFile(_ broker: ActionBroker, data: Data, features: Set<String>) throws -> (request: ActionRequest, outcome: ActionOutcome) {
        _ = broker.next(wait: 0, features: features)
        let done = expectation(description: "call")
        var outcome: ActionOutcome?
        DispatchQueue.global().async {
            let params = try! JSONSerialization.data(withJSONObject: ["chat": "me", "name": "a.bin", "data": data.base64EncodedString()])
            outcome = broker.call(action: "send_file", paramsJSON: params)
            done.fulfill()
        }
        let request = try XCTUnwrap(takeRequest(broker, features: features))
        XCTAssertTrue(broker.complete(id: request.id, result: .success(Data("{}".utf8))))
        wait(for: [done], timeout: 5)
        return (request, try XCTUnwrap(outcome))
    }

    func testBrokerOffloadsLargeDataOnlyForAnAppThatSaidItCan() throws {
        let broker = ActionBroker(journal: Journal(url: nil), reconnectWait: 0)
        broker.transfer = transfer
        let data = bytes(FileTransfer.threshold + 100)

        let modern = try sendFile(broker, data: data, features: [FileTransfer.feature])
        let params = try XCTUnwrap(JSONSerialization.jsonObject(with: modern.request.paramsJSON) as? [String: Any])
        let ref = try XCTUnwrap(TransferRef(params["data"]))
        XCTAssertEqual(modern.request.transferFiles, [ref.name])
        XCTAssertEqual(ref.bytes, data.count)
        XCTAssertEqual(modern.outcome, .success(Data("{}".utf8)))
        XCTAssertEqual(files(), [], "the broker deletes what Telegram didn't take")

        for features in [["agent_messages"], ["file_transfer"]] {
            let old = try sendFile(broker, data: data, features: Set(features))
            let oldParams = try XCTUnwrap(JSONSerialization.jsonObject(with: old.request.paramsJSON) as? [String: Any])
            XCTAssertEqual(oldParams["data"] as? String, data.base64EncodedString(), "a peer without \(FileTransfer.feature) gets inline data, never a plaintext file")
            XCTAssertEqual(old.request.transferFiles, [])
        }

        let small = try sendFile(broker, data: Data("tiny".utf8), features: [FileTransfer.feature])
        let smallParams = try XCTUnwrap(JSONSerialization.jsonObject(with: small.request.paramsJSON) as? [String: Any])
        XCTAssertEqual(smallParams["data"] as? String, Data("tiny".utf8).base64EncodedString())
    }

    func testBrokerRefusesParamsThatNameATransferFile() throws {
        let broker = ActionBroker(journal: Journal(url: nil), reconnectWait: 0)
        broker.transfer = transfer
        _ = broker.next(wait: 0, features: [FileTransfer.feature])
        let written = try XCTUnwrap(transfer.write(Data("x".utf8)))
        let params = try JSONSerialization.data(withJSONObject: ["chat": "me", "data": written.json])
        guard case let .failure(message) = broker.call(action: "send_file", paramsJSON: params, fromAgent: true) else {
            return XCTFail("a VM-made ref must be refused")
        }
        XCTAssertEqual(message, ActionBroker.refusedReference)
        let nested = try JSONSerialization.data(withJSONObject: ["chat": "me", "items": [["file": written.name, "sha256": written.sha256]]])
        guard case .failure = broker.call(action: "send_file", paramsJSON: nested) else {
            return XCTFail("a nested ref must be refused")
        }
        XCTAssertEqual(broker.notify(event: "assistant_message", params: ["text": "hi", "widget": ["file": "x", "sha256": "y"]]), .failure(ActionBroker.refusedReference))
        XCTAssertEqual(broker.notifyOnce(event: "assistant_message", params: ["file": ["name": "a", "data": written.json]]), .failure(ActionBroker.refusedReference))
        XCTAssertEqual(files(), [written.name])
    }

    func testInlineParamsGivesAnOldTelegramBase64AndKeepsTheFile() throws {
        let data = bytes(FileTransfer.threshold * 2)
        var params: [String: Any] = ["chat": "1", "text": "", "file": ["name": "a.png", "mime": "image/png", "data": data.base64EncodedString()]]
        let names = transfer.offloadParams(&params)
        XCTAssertEqual(names.count, 1)
        XCTAssertNotNil(TransferRef((params["file"] as? [String: Any])?["data"]))
        let inlined = try XCTUnwrap(transfer.inlineParams(try JSONSerialization.data(withJSONObject: params)))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: inlined) as? [String: Any])
        XCTAssertEqual(((object["file"] as? [String: Any])?["data"] as? String).flatMap { Data(base64Encoded: $0) }, data)
        XCTAssertEqual(files(), names)
        let path = transfer.directory.appendingPathComponent(names[0]).path
        let target = root.appendingPathComponent("target")
        try Data("other".utf8).write(to: target)
        try FileManager.default.removeItem(atPath: path)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target.path)
        XCTAssertNil(transfer.inlineParams(try JSONSerialization.data(withJSONObject: params)), "inlining validates the file like a read")
    }

    private func respond(_ server: ClientServer, _ method: String, _ path: String, _ body: [String: Any]) throws -> (Int, [String: Any]) {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer { close(fds[1]) }
        let request = HTTPRequest(method: method, target: path, headers: [], body: try JSONSerialization.data(withJSONObject: body))
        server.handle(request, writer: SocketWriter(fd: fds[0]))
        close(fds[0])
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(fds[1], &buffer, buffer.count)
            if count <= 0 {
                break
            }
            response.append(buffer, count: count)
        }
        let separator = try XCTUnwrap(response.range(of: Data("\r\n\r\n".utf8)))
        let head = String(decoding: response[..<separator.lowerBound], as: UTF8.self)
        let status = Int(head.split(separator: " ")[1]) ?? 0
        let object = (try? JSONSerialization.jsonObject(with: response[separator.upperBound...])) as? [String: Any] ?? [:]
        return (status, object)
    }

    private func pendingCall(_ broker: ActionBroker, action: String) throws -> (request: ActionRequest, done: XCTestExpectation, outcome: () -> ActionOutcome?) {
        _ = broker.next(wait: 0, features: [FileTransfer.feature])
        let done = expectation(description: action)
        var outcome: ActionOutcome?
        DispatchQueue.global().async {
            outcome = broker.call(action: action, paramsJSON: Data("{\"chat\":\"me\",\"message_id\":1}".utf8))
            done.fulfill()
        }
        let request = try XCTUnwrap(takeRequest(broker, features: [FileTransfer.feature]))
        return (request, done, { outcome })
    }

    func testClientServerAdvertisesAndTakesTransferredAudioAndResults() throws {
        var heard: Data?
        let hooks = ClientHooks(link: { nil }, status: { ["phase": "ready"] }, transcribe: { audio, _ in
            heard = audio
            return .success(HarnessTranscript(text: "hello", language: "en"))
        })
        let broker = ActionBroker(journal: Journal(url: nil), reconnectWait: 0)
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil), broker: broker)
        let (_, plain) = try respond(server, "GET", "/v1/status", [:])
        XCTAssertNil(plain["features"])
        server.transfer = transfer
        let (_, status) = try respond(server, "GET", "/v1/status", [:])
        XCTAssertEqual(status["features"] as? [String], [FileTransfer.feature])

        let audio = bytes(FileTransfer.threshold + 1)
        let audioRef = try XCTUnwrap(transfer.write(audio))
        let (code, text) = try respond(server, "POST", "/v1/transcribe", ["audio": audioRef.json])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(text["text"] as? String, "hello")
        XCTAssertEqual(heard, audio)
        let (inlineCode, _) = try respond(server, "POST", "/v1/transcribe", ["audio": Data("ogg".utf8).base64EncodedString()])
        XCTAssertEqual(inlineCode, 200)
        XCTAssertEqual(heard, Data("ogg".utf8))
        let (badCode, _) = try respond(server, "POST", "/v1/transcribe", ["audio": audioRef.json])
        XCTAssertEqual(badCode, 400, "a used ref is gone")

        let download = try pendingCall(broker, action: "download_media")
        let media = bytes(2 * FileTransfer.chunkSize + 1)
        let mediaRef = try XCTUnwrap(transfer.write(media))
        let (resultCode, _) = try respond(server, "POST", "/v1/actions/result", ["id": download.request.id, "ok": true, "result": ["name": "clip.mov", "bytes": media.count, "data": NSNull()], "transfers": [mediaRef.json.merging(["path": ["data"]]) { $1 }]])
        XCTAssertEqual(resultCode, 200)
        wait(for: [download.done], timeout: 5)
        guard case let .success(body)? = download.outcome() else {
            return XCTFail("the download should succeed")
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((object["data"] as? String).flatMap { Data(base64Encoded: $0) }, media)
        XCTAssertEqual(files(), [])
    }

    func testResultContentIsNeverReadAsAFile() throws {
        let broker = ActionBroker(journal: Journal(url: nil), reconnectWait: 0)
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), broker: broker)
        server.transfer = transfer
        let planted = try XCTUnwrap(transfer.write(Data("secret".utf8)))

        let script = try pendingCall(broker, action: "mini_app_script")
        let pageJSON: [String: Any] = ["value": ["data": planted.json, "huge": ref(String(repeating: "f", count: 32), bytes: 1).json.merging(["bytes": Int.max]) { $1 }]]
        let (code, _) = try respond(server, "POST", "/v1/actions/result", ["id": script.request.id, "ok": true, "result": pageJSON])
        XCTAssertEqual(code, 200)
        wait(for: [script.done], timeout: 5)
        guard case let .success(body)? = script.outcome() else {
            return XCTFail("a page's JSON is passed on as data")
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(((object["value"] as? [String: Any])?["data"] as? [String: Any])?["file"] as? String, planted.name, "a ref-shaped value inside a result stays plain JSON")
        XCTAssertEqual(files(), [planted.name], "the planted file was never opened")

        let declared = try pendingCall(broker, action: "mini_app_script")
        _ = try respond(server, "POST", "/v1/actions/result", ["id": declared.request.id, "ok": true, "result": ["data": NSNull()], "transfers": [planted.json.merging(["path": ["data"]]) { $1 }]])
        wait(for: [declared.done], timeout: 5)
        XCTAssertEqual(declared.outcome(), .failure("mini_app_script doesn't return files"))
        XCTAssertEqual(files(), [planted.name])

        let (unknown, _) = try respond(server, "POST", "/v1/actions/result", ["id": "not-pending", "ok": true, "result": ["data": NSNull()], "transfers": [planted.json.merging(["path": ["data"]]) { $1 }]])
        XCTAssertEqual(unknown, 404)
        XCTAssertEqual(files(), [planted.name], "an unknown id reads nothing")
    }
}

private extension Result where Failure == HarnessFailure {
    var failureText: String? {
        if case let .failure(error) = self {
            return error.message
        }
        return nil
    }
}
