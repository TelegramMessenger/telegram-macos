import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class DevInspectorBuildTests: XCTestCase {
    func testServerExistsOnlyInDebugBuilds() {
        #if DEBUG
        XCTAssertNotNil(NSClassFromString("LoomTools.DevInspectorServer"))
        #else
        XCTAssertNil(NSClassFromString("LoomTools.DevInspectorServer"))
        #endif
    }

    func testEveryInspectorSourceIsDebugOnly() throws {
        let tests = URL(fileURLWithPath: #filePath)
        let checkout = tests.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = checkout.appendingPathComponent("packages/Loom/Sources/LoomTools/Inspector")
        var files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        files.append(checkout.appendingPathComponent("Telegram-Mac/packages-integration/hooks/DevInspectorInstall.swift"))
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertTrue(source.hasPrefix("#if DEBUG\n"), file.lastPathComponent)
            XCTAssertTrue(source.hasSuffix("#endif"), file.lastPathComponent)
        }
    }
}

#if DEBUG
final class DevInspectorTests: XCTestCase {
    private let token = "a1b2c3"

    private func parse(_ object: [String: Any], input: Bool = false) -> Result<DevInspectorRequest, DevInspectorError> {
        DevInspectorRequest.parse(try! JSONSerialization.data(withJSONObject: object), token: token, inputAllowed: input)
    }

    private func error(_ result: Result<DevInspectorRequest, DevInspectorError>) -> DevInspectorError? {
        if case let .failure(error) = result { return error }
        return nil
    }

    func testParsesCommandAndArguments() throws {
        let request = try parse(["token": token, "cmd": "tree", "depth": 3, "window": "2", "id": "send"]).get()
        XCTAssertEqual(request.command, .tree)
        XCTAssertEqual(request.int("depth"), 3)
        XCTAssertEqual(request.int("window"), 2)
        XCTAssertEqual(request.string("id"), "send")
        XCTAssertNil(request.args["token"])
        XCTAssertNil(request.args["cmd"])
    }

    func testRejectsMissingOrWrongToken() {
        XCTAssertEqual(error(parse(["cmd": "windows"])), .unauthorized)
        XCTAssertEqual(error(parse(["token": "a1b2c4", "cmd": "windows"])), .unauthorized)
        XCTAssertEqual(error(parse(["token": "a1b2c", "cmd": "windows"])), .unauthorized)
        XCTAssertEqual(error(parse(["token": "", "cmd": "windows"])), .unauthorized)
        XCTAssertEqual(error(DevInspectorRequest.parse(Data("{\"token\":\"\",\"cmd\":\"windows\"}".utf8), token: "", inputAllowed: true)), .unauthorized)
    }

    func testRejectsMalformedAndUnknown() {
        XCTAssertEqual(error(DevInspectorRequest.parse(Data("not json".utf8), token: token, inputAllowed: false)), .malformed)
        XCTAssertEqual(error(DevInspectorRequest.parse(Data("[1]".utf8), token: token, inputAllowed: false)), .malformed)
        XCTAssertEqual(error(parse(["token": token])), .malformed)
        XCTAssertEqual(error(parse(["token": token, "cmd": "rm"]))?.code, "unknown_command")
        let huge = Data(repeating: 0x20, count: DevInspectorRequest.maxSize + 1)
        XCTAssertEqual(error(DevInspectorRequest.parse(huge, token: token, inputAllowed: false)), .malformed)
    }

    func testInputCommandsNeedTheToggle() {
        for command in ["click", "key", "type", "scroll", "fling"] {
            XCTAssertEqual(error(parse(["token": token, "cmd": command])), .inputDisabled, command)
            XCTAssertNil(error(parse(["token": token, "cmd": command], input: true)), command)
        }
        for command in ["windows", "shot", "tree", "screens", "open", "back", "close", "wait", "ping"] {
            XCTAssertNil(error(parse(["token": token, "cmd": command])), command)
        }
    }

    func testTokensAreRandomHex() {
        let a = DevInspectorToken.generate(), b = DevInspectorToken.generate()
        XCTAssertEqual(a.count, 64)
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(DevInspectorToken.matches(a, a))
        XCTAssertFalse(DevInspectorToken.matches(a, b))
    }

    func testResponsesAreJSONLines() throws {
        let ok = DevInspectorResponse.ok(["n": 1])
        XCTAssertEqual(ok.last, 0x0A)
        let body = try JSONSerialization.jsonObject(with: ok) as? [String: Any]
        XCTAssertEqual(body?["ok"] as? Bool, true)
        let failure = try JSONSerialization.jsonObject(with: DevInspectorResponse.failure(.hiddenChat)) as? [String: Any]
        XCTAssertEqual(failure?["ok"] as? Bool, false)
        XCTAssertEqual(failure?["error"] as? String, "hidden_chat")
    }

    private func makeView() throws -> (LoomView, NSWindow) {
        let source = """
        state on = true
        Screen {
            Header(text: "GENERAL")
            Card {
                LinkRow(title: "Language", id: "lang", value: "English")
                RowSeparator()
                SwitchRow(title: "Locked", on: false, id: "locked", enabled: false)
            }
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 700))
        container.addSubview(view)
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
        window.contentView = container
        view.updateNow()
        return (view, window)
    }

    func testTreeUsesWindowTopLeftFramesAndFlags() throws {
        let (view, window) = try makeView()
        defer { withExtendedLifetime(window) {} }
        let tree = DevInspectorTree.loom(view, screen: "test.screen", depth: 99, limit: 500)
        XCTAssertEqual(tree["screen"] as? String, "test.screen")
        XCTAssertEqual(tree["frame"] as? [Double], [0, 100, 400, 600])
        let elements = try XCTUnwrap(tree["elements"] as? [[String: Any]])
        let lang = try XCTUnwrap(elements.first { $0["id"] as? String == "lang" })
        XCTAssertEqual(lang["tappable"] as? Bool, true)
        let frame = try XCTUnwrap(lang["frame"] as? [Double])
        let local = try XCTUnwrap(DevInspectorTree.element("lang", in: view))
        XCTAssertEqual(frame[1], 100 + Double(local.minY), accuracy: 0.11)
        XCTAssertEqual(frame[2], Double(local.width), accuracy: 0.11)
        XCTAssertTrue(elements.contains { ($0["text"] as? String) == "Language" })
        let locked = try XCTUnwrap(elements.first { $0["id"] as? String == "locked" })
        XCTAssertEqual(locked["disabled"] as? Bool, true)
    }

    func testTreeDepthAndLimit() throws {
        let (view, window) = try makeView()
        defer { withExtendedLifetime(window) {} }
        let shallow = DevInspectorTree.loom(view, screen: nil, depth: 0, limit: 500)["elements"] as? [[String: Any]] ?? []
        XCTAssertTrue(shallow.allSatisfy { ($0["depth"] as? Int ?? 0) == 0 })
        XCTAssertNil(DevInspectorTree.loom(view, screen: nil, depth: 0, limit: 500)["screen"])
        let limited = DevInspectorTree.loom(view, screen: nil, depth: 99, limit: 2)["elements"] as? [[String: Any]] ?? []
        XCTAssertLessThanOrEqual(limited.count, 2)
    }

    func testLegacyTreeStopsAtLoomViews() throws {
        let (view, window) = try makeView()
        defer { withExtendedLifetime(window) {} }
        view.setAccessibilityIdentifier("main.loom")
        let items = DevInspectorTree.legacy(try XCTUnwrap(window.contentView), depth: 10, limit: 100)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1]["loom"] as? Bool, true)
        XCTAssertEqual(items[1]["axid"] as? String, "main.loom")
        XCTAssertTrue(DevInspectorTree.view(axid: "main.loom", in: window.contentView!) === view)
        XCTAssertEqual(DevInspectorTree.loomViews(in: window.contentView!).count, 1)
    }

    func testServerAnswersOnlyWithToken() throws {
        let directory = URL(fileURLWithPath: "/tmp/tgdi-\(getpid())-\(Int.random(in: 0 ..< 1_000_000))")
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = DevInspectorServer(socketPath: directory.appendingPathComponent("s").path, infoURL: directory.appendingPathComponent("info/inspector.json"), handler: { request, reply in
            reply(DevInspectorResponse.ok(["cmd": request.command.rawValue]))
        })
        try server.start()
        defer { server.stop() }
        let info = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: server.infoURL)) as? [String: Any])
        XCTAssertEqual(info["token"] as? String, server.token)
        let mode = try FileManager.default.attributesOfItem(atPath: server.infoURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        func send(_ line: String) -> [String: Any]? {
            let done = expectation(description: line)
            var result: [String: Any]?
            DispatchQueue.global().async {
                result = Self.roundTrip(server.socketPath, line)
                done.fulfill()
            }
            wait(for: [done], timeout: 10)
            return result
        }
        XCTAssertEqual(send("{\"token\":\"\(server.token)\",\"cmd\":\"ping\"}\n")?["cmd"] as? String, "ping")
        XCTAssertEqual(send("{\"token\":\"nope\",\"cmd\":\"ping\"}\n")?["error"] as? String, "unauthorized")
    }

    private static func roundTrip(_ path: String, _ line: String) -> [String: Any]? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (i, byte) in Array(path.utf8).enumerated() { raw[i] = byte }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return nil }
        _ = Array(line.utf8).withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
#endif
