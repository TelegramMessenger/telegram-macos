import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DictatorFlowTests: XCTestCase {
    private static func fixture(installed: Bool, managed: Bool, task: String = "idle", update: Bool = false) -> Value {
        .record([
            "app": installed ? .record(["path": .string("/Applications/Dictator.app"), "version": .string("1.2"), "build": .int(42), "running": .bool(true)]) : .null,
            "task": .record(["kind": .string(task), "progress": .int(30)]),
            "notice": update ? .record(["kind": .string("available"), "version": .string("1.3"), "sizeText": .string("10 MB"), "build": .int(43)]) : .null,
            "connection": .record(["kind": .string("connected"), "phase": .string("ready"), "ready": .bool(true), "paired": .bool(true), "hasKey": .bool(true)]),
            "enabled": .bool(true),
            "managesApp": .bool(managed),
            "dataPath": .string("/Users/test/Library/Application Support/Dictator"),
            "homePath": .string("/Users/test"),
        ])
    }

    private func run(initial: Value, record: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void) {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { directory.deleteLastPathComponent() }
        let source = try String(contentsOf: directory.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.dictator.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var publish: (Value) -> Void = { _ in }
        libraries.implementSource("dictator.status") { _, _, update in
            publish = update
            update(initial)
            return { record("unsubscribe") }
        }
        libraries.implementAction("ui.confirm") { args, _ in record(args[0].text) }
        libraries.implementAction("ui.done") { _, _ in record("close") }
        libraries.implementAction("dictator.install") { args, call in
            record("install")
            call.send(args[0].text, [])
        }
        libraries.implementAction("dictator.open") { _, _ in record("open") }
        libraries.implementAction("dictator.check") { _, _ in record("check") }
        libraries.implementAction("dictator.update") { args, _ in record("update-\(args[1].text)") }
        libraries.implementAction("dictator.uninstall") { _, _ in record("uninstall") }
        libraries.implementAction("dictator.showInFinder") { args, _ in record(args[0].isTruthy ? "showData" : "showApp") }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { value in publish(value); _ = runtime.flush() })
    }

    func testInstallAndReleaseNavigation() throws {
        var calls: [String] = []
        let (runtime, publish) = try run(initial: Self.fixture(installed: false, managed: false, task: "checking")) { calls.append($0) }
        runtime.handle("open", [.string("install")])
        XCTAssertTrue(calls.isEmpty)
        publish(Self.fixture(installed: false, managed: false))
        runtime.handle("open", [.string("install")])
        let delivered = expectation(description: "Release dismissal arrived")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        runtime.stopSources()
        XCTAssertEqual(calls, ["install", "close", "unsubscribe"])
    }

    func testInstalledActionsKeepOpenAndFinderAvailableWhileBusy() throws {
        var calls: [String] = []
        let (runtime, publish) = try run(initial: Self.fixture(installed: true, managed: true, update: true)) { calls.append($0) }
        for id in ["check", "update", "uninstall"] {
            runtime.handle("open", [.string(id)])
        }
        runtime.handle("uninstallConfirmed")
        publish(Self.fixture(installed: true, managed: true, task: "downloading"))
        for id in ["open", "app", "data", "check", "update", "uninstall"] {
            runtime.handle("open", [.string(id)])
        }
        runtime.handle("uninstallConfirmed")
        XCTAssertEqual(calls, ["check", "update-43", "uninstallConfirmed", "uninstall", "open", "showApp", "showData"])
    }

    private func elements(_ element: Element) -> [Element] {
        [element] + element.children.flatMap { elements($0) }
    }

    func testArtworkIsAnImageNotHostedMedia() throws {
        for installed in [false, true] {
            let (runtime, _) = try run(initial: Self.fixture(installed: installed, managed: true)) { _ in }
            let all = elements(runtime.root)
            XCTAssertFalse(all.contains { $0.kind == .media })
            let artwork = try XCTUnwrap(all.first { $0.style.id == "artwork" })
            XCTAssertEqual(artwork.kind, .image)
            XCTAssertEqual(artwork.style.image, "dictator:artwork")
            XCTAssertEqual(artwork.style.width, 80)
            XCTAssertEqual(artwork.style.height, 80)
            runtime.stopSources()
        }
    }
}
