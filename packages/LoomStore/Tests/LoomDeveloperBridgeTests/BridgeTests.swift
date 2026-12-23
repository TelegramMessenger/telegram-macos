import Foundation
import XCTest
@testable import LoomDeveloperBridge
@testable import LoomDeveloperClient

final class BridgeTests: XCTestCase {
    private func temporary() throws -> URL {
        let base: URL
        #if os(macOS)
        base = URL(fileURLWithPath: "/private/tmp")
        #else
        base = FileManager.default.temporaryDirectory
        #endif
        let url = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func permissions(of url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func setPermissions(_ permissions: Int, of url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    func testFramingAndSkinDraftLifetime() throws {
        var frame = DeveloperFrame(), oversized = DeveloperFrame(), multiple = DeveloperFrame()
        XCTAssertNil(try frame.append(Data(repeating: 32, count: DeveloperWire.frameLimit - 1)))
        XCTAssertEqual(try frame.append(Data([125, 10]))?.count, DeveloperWire.frameLimit)
        XCTAssertThrowsError(try oversized.append(Data(repeating: 65, count: DeveloperWire.frameLimit + 1)))
        XCTAssertThrowsError(try multiple.append(Data("{}\n{}\n".utf8)))

        let pairs = try DeveloperPairings(folder: DeveloperDirectory.privateFolder(temporary()))
        func draft(_ name: String, remember: Bool = true) throws -> URL {
            let drafts = try pairs.skinDrafts(for: try pairs.allow(name, remember: remember))
            try drafts.write("example.tgskin", bytes: Data("example".utf8))
            return drafts.url
        }
        let first = try draft("Studio"), session = try draft("Session", remember: false), second = try draft("Studio")
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.path))
        pairs.endSession()
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        try pairs.remove("Studio")
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
    }

    func testAuthorizationRevocationAndSessionPairings() throws {
        let folder = try DeveloperDirectory.privateFolder(temporary())
        let pairs = try DeveloperPairings(folder: folder)
        func auth(_ p: DeveloperPairings, _ m: String = "list_projects", _ t: String? = nil) throws -> DeveloperMethod {
            try p.authorize(DeveloperRequest(method: m, token: t))
        }
        for method in DeveloperMethod.allCases where ![.hello, .pair].contains(method) {
            XCTAssertThrowsError(try auth(pairs, method.rawValue)) { XCTAssertEqual(($0 as? DeveloperBridgeError)?.code, "unauthorized") }
        }
        XCTAssertEqual(try auth(pairs, "hello"), .hello)
        XCTAssertEqual(try pairs.authorize(DeveloperRequest(method: "pair", params: ["name": "Test"])), .pair)
        XCTAssertThrowsError(try pairs.allow("Test\nAllow"))
        let token = try pairs.allow("Test"), bytes = try XCTUnwrap(Data(base64Encoded: token))
        XCTAssertEqual(bytes.count, 32)
        XCTAssertEqual(DeveloperPairings.hash(Array("abc".utf8)).map { String(format: "%02x", $0) }.joined(),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(pairs.tools.first?.hash, DeveloperPairings.hash(Array(bytes)))
        XCTAssertFalse(String(decoding: try folder.read("clients"), as: UTF8.self).contains(token))
        let stored = try DeveloperPairings(folder: folder)
        XCTAssertEqual(try auth(stored, "list_projects", token), .list_projects)
        for m in ["read_chat", "messages", "contacts", "account", "actions", "inspect_window", "set_access"] { XCTAssertThrowsError(try auth(stored, m, token)) }
        try stored.remove("Test")
        XCTAssertThrowsError(try auth(stored, "list_projects", token))

        let sFolder = try DeveloperDirectory.privateFolder(temporary()), sp = try DeveloperPairings(folder: sFolder)
        let remembered = try sp.allow("Codex"), session = try sp.allow("Claude", remember: false)
        XCTAssertEqual(sp.tools.map(\.name), ["Codex", "Claude"]); XCTAssertEqual(sp.tools.map(\.remembered), [true, false])
        XCTAssertEqual(try auth(sp, "list_projects", session), .list_projects)
        XCTAssertFalse(String(decoding: try sFolder.read("clients"), as: UTF8.self).contains("Claude"))
        let reloaded = try DeveloperPairings(folder: sFolder)
        XCTAssertEqual(reloaded.tools.map(\.name), ["Codex"])
        XCTAssertThrowsError(try auth(reloaded, "list_projects", session))
        sp.endSession()
        XCTAssertThrowsError(try auth(sp, "list_projects", session))
        XCTAssertEqual(try auth(sp, "list_projects", remembered), .list_projects)
        let upgraded = try sp.allow("Claude", remember: false), kept = try sp.allow("Claude")
        XCTAssertThrowsError(try auth(sp, "list_projects", upgraded))
        XCTAssertEqual(try auth(DeveloperPairings(folder: sFolder), "list_projects", kept), .list_projects)
        _ = try sp.allow("Claude", remember: false)
        XCTAssertEqual(try DeveloperPairings(folder: sFolder).tools.map(\.name), ["Codex"])
    }

    func testConfinedFilesLinksPermissionsAndBudgets() throws {
        let root = try temporary(), folder = try DeveloperDirectory(root), outside = try temporary().appendingPathComponent("private")
        try Data("private".utf8).write(to: outside)
        try folder.write("documents/main.loom", bytes: Data("original".utf8))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("leaf"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("dir"), withDestinationURL: outside.deletingLastPathComponent())
        try FileManager.default.linkItem(at: outside, to: root.appendingPathComponent("hard"))
        for path in ["../private", "documents/../../private", outside.path, "documents//main.loom", "a\u{0}b", "leaf", "dir/private", "hard"] {
            XCTAssertThrowsError(try folder.read(path), path)
            XCTAssertThrowsError(try folder.write(path, bytes: Data()), path)
            XCTAssertThrowsError(try folder.remove(path), path)
        }
        XCTAssertEqual(try Data(contentsOf: outside), Data("private".utf8))
        let limit = Data(repeating: 1, count: DeveloperWire.fileLimit)
        try folder.write("limit", bytes: limit); XCTAssertEqual(try folder.read("limit"), limit)
        XCTAssertThrowsError(try folder.write("limit", bytes: limit + [0]))
        try (limit + [0]).write(to: root.appendingPathComponent("limit"))
        XCTAssertThrowsError(try folder.read("limit"))

        let hidden = try DeveloperDirectory(temporary())
        try hidden.write(".one", bytes: Data()); try hidden.write(".two", bytes: Data())
        XCTAssertThrowsError(try hidden.files(allowed: { _ in true }, descend: { _ in false }, limit: 1))
        XCTAssertEqual(try hidden.files(allowed: { _ in true }, descend: { _ in false }, limit: 2), [])

        let modeRoot = try temporary(), modeDir = try DeveloperDirectory(modeRoot), file = modeRoot.appendingPathComponent("main")
        try modeDir.write("main", bytes: Data()); try setPermissions(0o755, of: file)
        try modeDir.write("main", bytes: Data([1])); XCTAssertEqual(try permissions(of: file), 0o755)
        try FileManager.default.createSymbolicLink(at: modeRoot.appendingPathComponent("alias"), withDestinationURL: file)
        XCTAssertEqual(try modeDir.files(allowed: { _ in true }, descend: { _ in true }), ["main"])
        XCTAssertNoThrow(try DeveloperDirectory(URL(fileURLWithPath: "/tmp")))
        XCTAssertThrowsError(try DeveloperWire.encode(["bad": Date()]))
        XCTAssertFalse(DeveloperMethod.validName("Сlaude Code"))
        XCTAssertNoThrow(try DeveloperMethod.create_project.validate(["kind": "plugin", "name": "Été"]))
    }

    func testFolderIdentityFollowsTheFolderAndNotItsContents() throws {
        let root = try temporary(), folder = try DeveloperDirectory(root), identity = try folder.folderIdentity()
        try folder.write("plugin.json", bytes: Data("{}".utf8))
        try folder.write("documents/main.loom", bytes: Data())
        try folder.remove("plugin.json")
        try setPermissions(0o700, of: root)
        XCTAssertEqual(try DeveloperDirectory(root).folderIdentity(), identity)
        try FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        XCTAssertNotEqual(try DeveloperDirectory(root).folderIdentity(), identity)
    }

    #if !os(macOS)
    func testOnlySystemLinksInTheRootFolderAreFollowed() throws {
        let links = try FileManager.default.contentsOfDirectory(atPath: "/").filter { name in
            var isDirectory: ObjCBool = false
            return (try? FileManager.default.destinationOfSymbolicLink(atPath: "/" + name)) != nil
                && FileManager.default.fileExists(atPath: "/" + name, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        try XCTSkipIf(links.isEmpty, "This system has no linked folder in /")
        for name in links { XCTAssertNoThrow(try DeveloperDirectory(URL(fileURLWithPath: "/" + name)), name) }
        let root = try temporary(), target = root.appendingPathComponent("target"), link = root.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: target.appendingPathComponent("inside"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try DeveloperDirectory(link))
        XCTAssertThrowsError(try DeveloperDirectory(link.appendingPathComponent("inside")))
    }
    #endif

    func testClientKeepsItsTokensInTheApplicationSupportFolder() throws {
        let support = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        XCTAssertEqual(DeveloperClient().directory.path, support.resolvingSymlinksInPath().appendingPathComponent("Loom Developer CLI").path)
    }

    func testPlantedEndpointPermissionsLifecycleAndIdleDeadlines() throws {
        let url = try temporary().appendingPathComponent("private/socket")
        var handled = 0
        let start = {
            try DeveloperListener(url: url) { bytes, reply in
                handled += 1
                reply(DeveloperWire.response(id: (try? JSONDecoder().decode(DeveloperRequest.self, from: bytes))?.id, result: "hello"))
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let marker = Data("keep".utf8)
        try marker.write(to: url)
        XCTAssertThrowsError(try start()); XCTAssertEqual(try Data(contentsOf: url), marker)
        try FileManager.default.removeItem(at: url.deletingLastPathComponent())

        let server = try start()
        XCTAssertEqual(try permissions(of: url), 0o600)
        XCTAssertEqual(try permissions(of: url.deletingLastPathComponent()), 0o700)
        XCTAssertThrowsError(try start())
        let idle = try (0..<4).map { _ in try XCTUnwrap(DeveloperSocket(path: url.path, listening: false)) }
        let done = expectation(description: "peers")
        DispatchQueue.global().async {
            defer { done.fulfill() }
            do {
                XCTAssertThrowsError(try DeveloperConnection.call(DeveloperRequest(method: "hello"), endpoints: [url])) {
                    XCTAssertEqual(($0 as? DeveloperBridgeError)?.code, "busy")
                }
                for peer in idle {
                    let reply = try JSONSerialization.jsonObject(with: try DeveloperIO.readFrame(peer.descriptor, timeout: 4)) as? [String: Any]
                    XCTAssertEqual((reply?["error"] as? [String: String])?["code"], "timeout")
                }
                XCTAssertEqual(try DeveloperConnection.call(DeveloperRequest(method: "hello"), endpoints: [url]) as? String, "hello")
            } catch { XCTFail(error.localizedDescription) }
        }
        wait(for: [done], timeout: 6)
        XCTAssertEqual(handled, 1)
        server.stop()
        let stopped = expectation(description: "closed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)); stopped.fulfill()
        }
        wait(for: [stopped], timeout: 1)

        let next = try start()
        try FileManager.default.removeItem(at: url)
        let replacement = try XCTUnwrap(DeveloperSocket(path: url.path, listening: true))
        try withExtendedLifetime(replacement) {
            next.stop()
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType, .typeSocket)
            XCTAssertThrowsError(try start())
        }
    }
}
