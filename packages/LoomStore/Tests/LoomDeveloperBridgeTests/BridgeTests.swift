import DeveloperSocket
import Foundation
#if os(Windows)
import WinSDK
#endif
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
        #if os(Windows)
        var info = LoomFileInfo()
        guard loom_file_info_at(-1, url.path, &info), info.kind != LoomFileMissing else { return nil }
        return Int(info.permissions)
        #else
        return try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #endif
    }

    private func setPermissions(_ permissions: Int, of url: URL) throws {
        #if os(Windows)
        guard loom_file_set_permissions_at(url.path, UInt32(permissions)) else {
            throw DeveloperBridgeError("invalid_path", "Could not update permissions.")
        }
        #else
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        #endif
    }

    #if os(Windows)
    private func winPath(_ url: URL) -> String {
        var path = url.path
        if path.hasPrefix("/"), path.count >= 3, path[path.index(path.startIndex, offsetBy: 2)] == ":" {
            path.removeFirst()
        }
        return path.replacingOccurrences(of: "/", with: "\\")
    }

    private func createHardLink(from source: URL, to destination: URL) throws {
        let ok = winPath(destination).withCString(encodedAs: UTF16.self) { dst in
            winPath(source).withCString(encodedAs: UTF16.self) { src in
                CreateHardLinkW(dst, src, nil)
            }
        }
        XCTAssertTrue(ok)
    }

    private func createJunction(at link: URL, to target: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        process.arguments = ["/c", "mklink", "/J", winPath(link), winPath(target)]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func isSocketFile(_ url: URL) -> Bool {
        var info = LoomFileInfo()
        return loom_file_info_at(-1, url.path, &info) && info.kind == LoomFileSocket
    }

    private func addDenyAce(to url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\icacls.exe")
        process.arguments = [winPath(url), "/deny", "*S-1-5-7:(R)"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
    #endif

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
        #if os(Windows)
        try createHardLink(from: outside, to: root.appendingPathComponent("hard"))
        try createJunction(at: root.appendingPathComponent("junction"), to: outside.deletingLastPathComponent())
        let symlinksSupported = (try? FileManager.default.createSymbolicLink(at: root.appendingPathComponent("leaf"), withDestinationURL: outside)) != nil
        if symlinksSupported {
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("dir"), withDestinationURL: outside.deletingLastPathComponent())
        }
        var denied = ["../private", "documents/../../private", outside.path, "documents//main.loom", "a\u{0}b", "documents\\main.loom", "documents\\..\\private", "main.loom:stream", "hard", "junction/private"]
        if symlinksSupported { denied += ["leaf", "dir/private"] }
        #else
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("leaf"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("dir"), withDestinationURL: outside.deletingLastPathComponent())
        try FileManager.default.linkItem(at: outside, to: root.appendingPathComponent("hard"))
        let denied = ["../private", "documents/../../private", outside.path, "documents//main.loom", "a\u{0}b", "leaf", "dir/private", "hard"]
        #endif
        for path in denied {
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
        #if os(Windows)
        try modeDir.write("main", bytes: Data()); try setPermissions(0o644, of: file)
        try modeDir.write("main", bytes: Data([1])); XCTAssertEqual(try permissions(of: file), 0o644)
        try modeDir.write("main", bytes: Data([2]), preservePermissions: false); XCTAssertEqual(try permissions(of: file), 0o600)
        try createHardLink(from: file, to: modeRoot.appendingPathComponent("hard"))
        try createJunction(at: modeRoot.appendingPathComponent("jdir"), to: modeRoot)
        _ = try? FileManager.default.createSymbolicLink(at: modeRoot.appendingPathComponent("alias"), withDestinationURL: file)
        XCTAssertEqual(try modeDir.files(allowed: { _ in true }, descend: { _ in true }), [])
        try FileManager.default.removeItem(at: modeRoot.appendingPathComponent("hard"))
        XCTAssertEqual(try modeDir.files(allowed: { _ in true }, descend: { _ in true }), ["main"])
        XCTAssertNoThrow(try DeveloperDirectory(FileManager.default.temporaryDirectory))
        #else
        try modeDir.write("main", bytes: Data()); try setPermissions(0o755, of: file)
        try modeDir.write("main", bytes: Data([1])); XCTAssertEqual(try permissions(of: file), 0o755)
        try FileManager.default.createSymbolicLink(at: modeRoot.appendingPathComponent("alias"), withDestinationURL: file)
        XCTAssertEqual(try modeDir.files(allowed: { _ in true }, descend: { _ in true }), ["main"])
        XCTAssertNoThrow(try DeveloperDirectory(URL(fileURLWithPath: "/tmp")))
        #endif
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

    #if os(Linux)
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

    #if os(Windows)
    func testReparsePointsInDirectoryPathsAreRejected() throws {
        let root = try temporary(), target = root.appendingPathComponent("target"), junction = root.appendingPathComponent("junction")
        try FileManager.default.createDirectory(at: target.appendingPathComponent("inside"), withIntermediateDirectories: true)
        try createJunction(at: junction, to: target)
        XCTAssertThrowsError(try DeveloperDirectory(junction))
        XCTAssertThrowsError(try DeveloperDirectory(junction.appendingPathComponent("inside")))
        let symlink = root.appendingPathComponent("symlink")
        if (try? FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: target)) != nil {
            XCTAssertThrowsError(try DeveloperDirectory(symlink))
            XCTAssertThrowsError(try DeveloperDirectory(symlink.appendingPathComponent("inside")))
        }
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
        #if os(Windows)
        XCTAssertTrue(loom_file_remove(-1, url.path))
        #else
        try FileManager.default.removeItem(at: url)
        #endif
        let replacement = try XCTUnwrap(DeveloperSocket(path: url.path, listening: true))
        try withExtendedLifetime(replacement) {
            next.stop()
            #if os(Windows)
            XCTAssertTrue(isSocketFile(url))
            #else
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType, .typeSocket)
            #endif
            XCTAssertThrowsError(try start())
        }
        #if os(Windows)
        _ = loom_file_remove(-1, url.path)
        #endif
    }

    func testSubdirectoriesRollbackLockNonPrivateSocketAndEarlyDisconnect() throws {
        let root = try temporary(), folder = try DeveloperDirectory(root)
        try folder.write("documents/nested/main.loom", bytes: Data("v1".utf8))
        try folder.write("ignored/other.txt", bytes: Data("x".utf8))
        XCTAssertEqual(try folder.files(allowed: { $0.hasSuffix(".loom") }, descend: { $0 != "ignored" }), ["documents/nested/main.loom"])

        let before = try folder.identity("documents/nested/main.loom")
        XCTAssertThrowsError(try folder.write("documents/nested/main.loom", bytes: Data("v2".utf8), beforeReplace: {
            throw DeveloperBridgeError("aborted", "Abort write.")
        }))
        XCTAssertEqual(try folder.read("documents/nested/main.loom"), Data("v1".utf8))
        XCTAssertEqual(try folder.identity("documents/nested/main.loom"), before)
        let nestedContents = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("documents/nested").path)
        XCTAssertEqual(nestedContents, ["main.loom"])

        final class OrderBox: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func append(_ item: String) {
                lock.lock()
                items.append(item)
                lock.unlock()
            }
            func snapshot() -> [String] {
                lock.lock()
                defer { lock.unlock() }
                return items
            }
        }
        let entered = expectation(description: "lock entered"), secondDone = expectation(description: "second lock")
        let lockRelease = DispatchSemaphore(value: 0)
        let order = OrderBox()
        DispatchQueue.global().async {
            try? folder.exclusively {
                order.append("first-start")
                entered.fulfill()
                lockRelease.wait()
                order.append("first-end")
            }
        }
        wait(for: [entered], timeout: 2)
        DispatchQueue.global().async {
            try? folder.exclusively {
                order.append("second")
            }
            secondDone.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.1)
        lockRelease.signal()
        wait(for: [secondDone], timeout: 3)
        XCTAssertEqual(order.snapshot(), ["first-start", "first-end", "second"])

        let url = try temporary().appendingPathComponent("private/socket")
        let server = try DeveloperListener(url: url) { bytes, reply in
            reply(DeveloperWire.response(id: (try? JSONDecoder().decode(DeveloperRequest.self, from: bytes))?.id, result: "ok"))
        }
        defer { server.stop() }
        let early = expectation(description: "early disconnect")
        DispatchQueue.global().async {
            defer { early.fulfill() }
            for _ in 0..<3 {
                let peer = DeveloperSocket(path: url.path, listening: false)
                peer?.invalidate()
            }
            do {
                let value = try DeveloperConnection.call(DeveloperRequest(method: "hello"), endpoints: [url]) as? String
                XCTAssertEqual(value, "ok")
            } catch { XCTFail(error.localizedDescription) }
        }
        wait(for: [early], timeout: 5)

        #if os(Windows)
        let aclFile = root.appendingPathComponent("acl-check")
        try folder.write("acl-check", bytes: Data([1]))
        XCTAssertEqual(try permissions(of: aclFile), 0o600)
        try addDenyAce(to: aclFile)
        XCTAssertEqual(try permissions(of: aclFile), 0o644)
        #endif

        try setPermissions(0o644, of: url)
        let rejected = expectation(description: "non-private rejected")
        DispatchQueue.global().async {
            defer { rejected.fulfill() }
            do {
                _ = try DeveloperConnection.call(DeveloperRequest(method: "hello"), endpoints: [url])
                XCTFail("Expected non-private socket to be rejected.")
            } catch {
                XCTAssertEqual((error as? DeveloperBridgeError)?.code, "unavailable")
            }
        }
        wait(for: [rejected], timeout: 5)
    }
}
