import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StorageUsageTabsFlowTests: XCTestCase {
    func testTabsUseIntrinsicLoomSegmentsWithLocalizedTitles() throws {
        let runtime = try makeRuntime()
        let control = try control(in: runtime)
        XCTAssertEqual(control.kind, .segments)
        XCTAssertEqual(control.style.id, "tabs")
        XCTAssertTrue(control.style.overlapping)

        update(runtime, tabs: ["peers", "media", "files", "music", "voice"], selected: 0)
        XCTAssertTrue(control === (try self.control(in: runtime)))
        XCTAssertEqual(control.style.steps, .list([
            tab("peers", "Chats"), tab("media", "Media"), tab("files", "Files"), tab("music", "Music"), tab("voice", "Voice"),
        ]))
        XCTAssertEqual(control.style.value, 0)
    }

    func testOnlyAvailableTabsArePresentAndSelectionCanBeAbsent() throws {
        let runtime = try makeRuntime()
        update(runtime, tabs: ["media", "files"], selected: 1)
        let control = try control(in: runtime)
        XCTAssertEqual(control.style.steps, .list([tab("media", "Media"), tab("files", "Files")]))
        XCTAssertEqual(control.style.value, 1)

        update(runtime, tabs: ["media", "files"], selected: -1)
        XCTAssertEqual(control.style.value, -1)

        update(runtime, tabs: [], selected: -1)
        XCTAssertEqual(control.style.steps, .list([]))
        XCTAssertEqual(control.style.value, -1)
    }

    private func control(in runtime: LoomRuntime) throws -> Element {
        if runtime.root.style.id == "tabs" { return runtime.root }
        var control: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == "tabs" { control = element }
        }
        return try XCTUnwrap(control)
    }

    private func tab(_ id: String, _ title: String) -> Value {
        .record(["id": .string(id), "title": .string("StorageUsage.Segment." + title)])
    }

    private func makeRuntime() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("DataUsageUI/Sources/DataUsageUI/Loom/storage.tabs.loom")
        let document = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, trust: .app)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func update(_ runtime: LoomRuntime, tabs: [String], selected: Int) {
        runtime.set("tabs", .list(tabs.map { .string($0) }))
        runtime.set("selection", .int(selected))
        _ = runtime.flush()
    }
}
