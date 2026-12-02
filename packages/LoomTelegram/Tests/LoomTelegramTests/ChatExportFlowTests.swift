import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatExportFlowTests: XCTestCase {
    private final class Calls {
        var events: [Call] = []
        var replies: [String: [Value]] = [:]
    }

    private struct Call: Equatable {
        let name: String
        let args: [Value]
    }

    private let photos = "_id_export_photos"
    private let files = "_id_export_files"
    private let downloads: Value = .record(["path": .string("/Users/Lab/Downloads"), "title": .string("Downloads")])

    private func screen(_ calls: Calls, folder: Value? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatExportUI/Sources/ChatExportUI/Loom/chat.export.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("chatExport.size") { args in
            let size = args[0].asInt ?? 0
            let label = size == -1 ? "Unlimited" : size >= 1024 ? "\(size / 1024) GB" : "\(size) MB"
            return .record(["title": .string(label), "caption": .string("Size limit: \(label)")])
        }
        for name in ["ui.menu", "ui.shake", "ui.done", "chatExport.pickDay", "chatExport.pickFolder", "chatExport.start"] {
            libraries.implementAction(name) { args, call in
                calls.events.append(Call(name: name, args: args))
                if let event = args.first?.asString, let reply = calls.replies.removeValue(forKey: event) {
                    call.send(event, reply)
                }
            }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("export.chat"))
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: doc, initialState: [
            "folder": folder ?? downloads,
            "sizes": .list([10, 50, 100, 500, 1024, 2048, -1].map(Value.int)),
        ], libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        let delivered = expectation(description: "Replies delivered for \(id)")
        DispatchQueue.main.async {
            DispatchQueue.main.async { delivered.fulfill() }
        }
        wait(for: [delivered], timeout: 1)
        _ = runtime.flush()
    }

    private func texts(_ element: Element) -> [String] {
        (element.kind == .text ? [element.style.text] : []) + element.children.flatMap(texts)
    }

    private func checked(_ label: String, _ id: Value, _ checked: Bool) -> Value {
        .record(["title": .string(label), "id": id, "checked": .bool(checked)])
    }

    private func day(_ start: Int, _ next: Int, _ title: String) -> Value {
        .record(["start": .int(start), "next": .int(next), "title": .string(title)])
    }

    func testMediaExpansionAndMasterSwitchAreIndependent() throws {
        let runtime = try screen(Calls())
        XCTAssertNil(row(runtime, photos))
        XCTAssertEqual(texts(try XCTUnwrap(row(runtime, "media"))), ["ChatExport.MediaSection", "7/7"])
        try tap(runtime, "media")
        try tap(runtime, photos)
        XCTAssertEqual(runtime.value(of: "excluded"), .list([.string(photos)]))
        XCTAssertEqual(texts(try XCTUnwrap(row(runtime, "media"))).last, "6/7")
        try tap(runtime, "allMedia")
        XCTAssertEqual(runtime.value(of: "excluded")?.asList?.count, 7)
        XCTAssertNotNil(row(runtime, files))
        XCTAssertEqual(texts(try XCTUnwrap(row(runtime, "media"))).last, "0/7")
        try tap(runtime, "allMedia")
        XCTAssertEqual(runtime.value(of: "excluded"), .list([]))
        try tap(runtime, "media")
        XCTAssertNil(row(runtime, photos))
        XCTAssertEqual(texts(try XCTUnwrap(row(runtime, "media"))).last, "7/7")
    }

    func testMissingDestinationShakesAndFolderReplyUpdatesIt() throws {
        let calls = Calls()
        let runtime = try screen(calls, folder: .null)
        XCTAssertEqual(texts(try XCTUnwrap(row(runtime, "folder"))).last, "ChatExport.ChoosePath")
        runtime.handle("primary")
        try tap(runtime, "folder")
        XCTAssertEqual(runtime.value(of: "folder"), .null)
        calls.replies["folderPicked"] = [downloads]
        try tap(runtime, "folder")
        XCTAssertEqual(runtime.value(of: "folder"), downloads)
        XCTAssertEqual(texts(try XCTUnwrap(row(runtime, "folder"))).last, "Downloads")
        XCTAssertEqual(calls.events, [
            Call(name: "ui.shake", args: [.string("folder")]),
            Call(name: "chatExport.pickFolder", args: [.string("folderPicked")]),
            Call(name: "chatExport.pickFolder", args: [.string("folderPicked")]),
        ])
    }

    func testCalendarUsesDateOnlyValuesAndClampsTheOtherEndpoint() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let earlier = day(1_709_955_600, 1_710_042_000, "Mar 9, 2024")
        let later = day(1_710_042_000, 1_710_124_800, "Mar 10, 2024")
        calls.replies["untilMenu"] = [.string("choose")]
        calls.replies["untilPicked"] = [earlier]
        try tap(runtime, "until")
        XCTAssertEqual(calls.events, [
            Call(name: "ui.menu", args: [.string("untilMenu"), .list([
                checked("ChatExport.Controller.RangePresent", .string("clear"), true),
                .record(["title": .string("ChatExport.Controller.ChooseDate"), "id": .string("choose")]),
            ])]),
            Call(name: "chatExport.pickDay", args: [.string("untilPicked"), .string("until"), .null]),
        ])
        calls.replies["fromMenu"] = [.string("choose")]
        calls.replies["fromPicked"] = [later]
        try tap(runtime, "from")
        XCTAssertEqual(runtime.value(of: "from"), later)
        XCTAssertEqual(runtime.value(of: "until"), later)
        XCTAssertEqual(texts(try XCTUnwrap(row(runtime, "until"))).last, "Mar 10, 2024")

        calls.replies["untilMenu"] = [.string("choose")]
        calls.replies["untilPicked"] = [earlier]
        try tap(runtime, "until")
        XCTAssertEqual(calls.events.last, Call(name: "chatExport.pickDay", args: [.string("untilPicked"), .string("until"), .int(1_710_042_000)]))
        XCTAssertEqual(runtime.value(of: "from"), earlier)
        XCTAssertEqual(runtime.value(of: "until"), earlier)

        calls.replies["fromMenu"] = [.string("clear")]
        try tap(runtime, "from")
        calls.replies["untilMenu"] = [.string("clear")]
        try tap(runtime, "until")
        XCTAssertEqual(runtime.value(of: "from"), .null)
        XCTAssertEqual(runtime.value(of: "until"), .null)
    }

    func testExportSendsSelectedMediaLimitLocalDateBoundsAndEncryption() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.replies["sizePicked"] = [.int(-1)]
        try tap(runtime, "size")
        XCTAssertEqual(calls.events, [
            Call(name: "ui.menu", args: [.string("sizePicked"), .list([
                checked("10 MB", .int(10), false),
                checked("50 MB", .int(50), false),
                checked("100 MB", .int(100), true),
                checked("500 MB", .int(500), false),
                checked("1 GB", .int(1024), false),
                checked("2 GB", .int(2048), false),
                checked("Unlimited", .int(-1), false),
            ])]),
        ])
        XCTAssertEqual(texts(try XCTUnwrap(row(runtime, "size"))).last, "Unlimited")
        try tap(runtime, "allMedia")
        try tap(runtime, "media")
        try tap(runtime, files)
        try tap(runtime, "encrypted")
        XCTAssertTrue(texts(runtime.root).contains("EncryptedExport.RegularDescription"))
        let date = day(1_710_042_000, 1_710_124_800, "Mar 10, 2024")
        runtime.handle("fromPicked", [date])
        runtime.handle("untilPicked", [date])
        runtime.handle("primary")
        runtime.handle("primary")
        XCTAssertEqual(calls.events.count, 3)
        XCTAssertEqual(Array(calls.events.suffix(2)), [
            Call(name: "chatExport.start", args: [.list([.string(files)]), .int(-1), .string("/Users/Lab/Downloads"), .int(1_710_042_000), .int(1_710_124_800), .bool(false)]),
            Call(name: "ui.done", args: []),
        ])
    }
}
