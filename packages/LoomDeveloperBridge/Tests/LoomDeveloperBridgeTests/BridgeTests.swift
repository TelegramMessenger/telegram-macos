import CommonCrypto
import Darwin
import DeveloperSocket
import XCTest
@testable import LoomDeveloperBridge

final class BridgeTests: XCTestCase {
    func temporary() throws -> URL {
        let url = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testFraming() throws {
        var frame = DeveloperFrame()
        XCTAssertNil(try frame.append(Data(repeating: 32, count: DeveloperWire.frameLimit - 1)))
        XCTAssertEqual(try frame.append(Data([125, 10]))?.count, DeveloperWire.frameLimit)
        var oversized = DeveloperFrame()
        XCTAssertThrowsError(try oversized.append(Data(repeating: 65, count: DeveloperWire.frameLimit + 1)))
        var multiple = DeveloperFrame()
        XCTAssertThrowsError(try multiple.append(Data("{}\n{}\n".utf8)))
    }

    func testAuthorizationAndRevocation() throws {
        let folder = try DeveloperDirectory.privateFolder(temporary())
        let pairs = try DeveloperPairings(folder: folder)
        for method in DeveloperMethod.allCases where ![.hello, .pair].contains(method) {
            XCTAssertThrowsError(try pairs.authorize(DeveloperRequest(method: method.rawValue))) {
                XCTAssertEqual(($0 as? DeveloperBridgeError)?.code, "unauthorized")
            }
        }
        XCTAssertEqual(try pairs.authorize(DeveloperRequest(method: "hello")), .hello)
        XCTAssertEqual(try pairs.authorize(DeveloperRequest(method: "pair", params: ["name": "Test"])), .pair)
        XCTAssertThrowsError(try pairs.allow("Test\nAllow"))
        let token = try pairs.allow("Test")
        let bytes = try XCTUnwrap(Data(base64Encoded: token))
        XCTAssertEqual(bytes.count, 32)
        var hash = [UInt8](repeating: 0, count: 32)
        _ = CC_SHA256(Array(bytes), 32, &hash)
        XCTAssertEqual(pairs.tools.first?.hash, Data(hash))
        XCTAssertFalse(String(decoding: try folder.read("clients"), as: UTF8.self).contains(token))
        let stored = try DeveloperPairings(folder: folder)
        let query = DeveloperRequest(method: "list_projects", token: token)
        XCTAssertEqual(try stored.authorize(query), .list_projects)
        for method in ["read_chat", "messages", "contacts", "account", "actions", "inspect_window", "set_access"] {
            XCTAssertThrowsError(try stored.authorize(DeveloperRequest(method: method, token: token)))
        }
        try stored.remove("Test")
        XCTAssertThrowsError(try stored.authorize(query))
    }

    func testConfinedFiles() throws {
        let root = try temporary()
        let folder = try DeveloperDirectory(root)
        let outside = try temporary().appendingPathComponent("private")
        try Data("private".utf8).write(to: outside)
        try folder.write("documents/main.loom", bytes: Data("original".utf8))
        for path in ["../private", "documents/../../private", outside.path, "documents//main.loom", "a\u{0}b"] {
            XCTAssertThrowsError(try folder.read(path))
            XCTAssertThrowsError(try folder.write(path, bytes: Data()))
            XCTAssertThrowsError(try folder.remove(path))
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("leaf"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("dir"), withDestinationURL: outside.deletingLastPathComponent())
        XCTAssertEqual(link(outside.path, root.appendingPathComponent("hard").path), 0)
        for path in ["leaf", "dir/private", "hard"] {
            XCTAssertThrowsError(try folder.read(path))
            XCTAssertThrowsError(try folder.write(path, bytes: Data()))
            XCTAssertThrowsError(try folder.remove(path))
        }
        XCTAssertEqual(try Data(contentsOf: outside), Data("private".utf8))
        let limit = Data(repeating: 1, count: DeveloperWire.fileLimit)
        try folder.write("limit", bytes: limit)
        XCTAssertEqual(try folder.read("limit"), limit)
        XCTAssertThrowsError(try folder.write("limit", bytes: limit + [0]))
        try (limit + [0]).write(to: root.appendingPathComponent("limit"))
        XCTAssertThrowsError(try folder.read("limit"))
    }

    func testHiddenEntriesCountAgainstDirectoryBudget() throws {
        let directory = try DeveloperDirectory(temporary())
        try directory.write(".one", bytes: Data())
        try directory.write(".two", bytes: Data())
        XCTAssertThrowsError(try directory.files(allowed: { _ in true }, descend: { _ in false }, limit: 1))
        XCTAssertEqual(try directory.files(allowed: { _ in true }, descend: { _ in false }, limit: 2), [])
    }

    func testPlantedEndpointAndImmediateRestart() throws {
        let root = try temporary()
        let url = root.appendingPathComponent("s")
        let marker = Data("keep".utf8)
        let start = { try DeveloperListener(url: url) { _, _ in } }
        try marker.write(to: url)
        XCTAssertThrowsError(try start())
        XCTAssertEqual(try Data(contentsOf: url), marker)
        try FileManager.default.removeItem(at: url)
        let server = try start()
        XCTAssertThrowsError(try start())
        server.stop()
        let next = try start()
        XCTAssertEqual(unlink(url.path), 0)
        let replacement = try XCTUnwrap(DeveloperSocket(path: url.path, listening: true))
        try withExtendedLifetime(replacement) {
            next.stop()
            var info = stat()
            XCTAssertEqual(lstat(url.path, &info), 0)
            XCTAssertEqual(info.st_mode & S_IFMT, S_IFSOCK)
            XCTAssertThrowsError(try start())
        }
    }

    func testIdleConnectionsReceiveDeadlineAndExcessPeerReceivesBusy() throws {
        let url = try temporary().appendingPathComponent("s")
        let server = try DeveloperListener(url: url) { bytes, reply in
            let id = (try? JSONDecoder().decode(DeveloperRequest.self, from: bytes))?.id
            reply(DeveloperWire.response(id: id, result: "ready"))
        }
        defer { server.stop() }
        let idle = try (0..<4).map { _ in try XCTUnwrap(DeveloperSocket(path: url.path, listening: false)) }
        let done = expectation(description: "idle peers expire")
        DispatchQueue.global().async {
            defer { done.fulfill() }
            do {
                XCTAssertThrowsError(try DeveloperConnection.call(DeveloperRequest(method: "hello"), endpoints: [url])) {
                    XCTAssertEqual(($0 as? DeveloperBridgeError)?.code, "busy")
                }
                for peer in idle {
                    let line = try DeveloperIO.readFrame(peer.descriptor, timeout: 4)
                    let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any]
                    XCTAssertEqual((reply?["error"] as? [String: String])?["code"], "timeout")
                }
                XCTAssertEqual(try DeveloperConnection.call(DeveloperRequest(method: "hello"), endpoints: [url]) as? String, "ready")
            } catch { XCTFail(error.localizedDescription) }
        }
        wait(for: [done], timeout: 6)
    }

    func testListingSkipsLinksAndReplacementsKeepMode() throws {
        let root = try temporary()
        let directory = try DeveloperDirectory(root)
        let file = root.appendingPathComponent("main")
        try directory.write("main", bytes: Data())
        XCTAssertEqual(chmod(file.path, 0o755), 0)
        try directory.write("main", bytes: Data([1]))
        var info = stat()
        XCTAssertEqual(lstat(file.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o755)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: file)
        XCTAssertEqual(try directory.files(allowed: { _ in true }, descend: { _ in true }), ["main"])
        XCTAssertNoThrow(try DeveloperDirectory(URL(fileURLWithPath: "/tmp")))
        XCTAssertThrowsError(try DeveloperWire.encode(["bad": Date()]))
        XCTAssertFalse(DeveloperMethod.validName("Сlaude Code"))
        XCTAssertNoThrow(try DeveloperMethod.create_project.validate(["kind": "plugin", "name": "Été"]))
    }

    func testSocketPermissionsAndLifecycle() throws {
        let url = try temporary().appendingPathComponent("private/socket")
        var handled = 0
        let server = try DeveloperListener(url: url) { bytes, reply in
            handled += 1
            let request = try? JSONDecoder().decode(DeveloperRequest.self, from: bytes)
            reply(DeveloperWire.response(id: request?.id, result: "hello"))
        }
        var info = stat()
        XCTAssertEqual(lstat(url.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(lstat(url.deletingLastPathComponent().path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
        let done = expectation(description: "hello")
        DispatchQueue.global().async {
            XCTAssertEqual(try? DeveloperConnection.call(DeveloperRequest(method: "hello"), endpoints: [url]) as? String, "hello")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(handled, 1)
        server.stop()
        let stopped = expectation(description: "closed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            stopped.fulfill()
        }
        wait(for: [stopped], timeout: 1)
    }
}
