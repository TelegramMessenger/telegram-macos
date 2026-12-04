import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of chatExportProgressModal, fullExportProgressModal and FullExportController (ChatExportController.swift), each covered below:
 Chat export progress
 1. Titled ChatExport.ExportingTitle with a red Cancel button; analytics export.chat.progress.
 2. The password box with its copy button only for an encrypted export; copy copies the password.
 3. The chat title header and the message progress row; the Downloading files section only when media is exported.
 4. The modal closes by itself when the export completes or fails.
 5. Cancel stops the export and closes.
 Account export progress
 6. PROGRESS header; the preparing bar before the first chat; the current chat row with its "i / n" status while a chat is exported, then the Downloading (files) section with the message bar and, with media, the media bar.
 7. A failure shows its text; a finished export shows Show in Finder, which reveals the folder.
 8. Every failed chat shows with Failed and its reason.
 9. Completing without failures closes the modal; after a failure or failed chats the button turns into an accent OK that hides the banner and closes.
 Account export settings
 10. Default sections personal info, contacts, stories, personal chats and private groups; each switch toggles its section.
 11. Chats and media collapse with an on/total count; expanding shows their switches; the row switch turns all on when none is on, otherwise all off.
 12. Size limit and format menus, the folder picker and the folder path under it.
 13. Export without a folder shakes the folder row; with one it starts the export with the sections, media, size, path, format and encryption, and closes when the export starts; a second press does nothing.
 14. The encryption switch toggles and changes the footer.
*/
final class ExportProgressFlowTests: XCTestCase {
    private final class Calls {
        var update: ((Value) -> Void)?
        var peerArgs: [[Value]] = []
        var updatePeers: ((Value) -> Void)?
        var actions: [String] = []
        var starts: [[Value]] = []
        var startCall: LoomCall?
        var menus: [(String, Value)] = []
        var shakes: [String] = []
        var results: [Value] = []
    }

    private func screen(_ id: String, _ calls: Calls, state: [String: Value] = [:]) throws -> (LoomRuntime, Document) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatExportUI/Sources/ChatExportUI/Loom/\(id).loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("exportProgress.state") { _, _, update in
            calls.update = update
            return { calls.actions.append("stopped") }
        }
        libraries.implementSource("peers.get") { args, _, update in
            calls.peerArgs.append(args)
            calls.updatePeers = update
            return {}
        }
        for name in ["cancel", "copyPassword", "showInFinder"] {
            libraries.implementAction("exportProgress." + name) { _, _ in calls.actions.append(name) }
        }
        libraries.implementAction("chatExport.pickFolder") { args, call in
            calls.actions.append("pickFolder")
            call.send(args[0].text, [.record(["path": .string("/Users/lab/Exports")])])
        }
        libraries.implementAction("fullExport.start") { args, call in
            calls.starts.append(args)
            calls.startCall = call
        }
        libraries.implementAction("ui.menu") { args, _ in calls.menus.append((args[0].text, args[1])) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
        let strings: [String: String] = [
            "ChatExport.DownloadingFiles": "DOWNLOADING FILES",
            "ChatExport.Downloading": "DOWNLOADING",
            "ChatExport.MessagesProgress": "{done} of {total} messages",
            "ChatExport.Failed": "Failed",
            "Context.ShowInFinder": "Show In Finder",
            "EncryptedExport.Encrypting": "Encrypting %@",
            "ExportData.OverallHeader": "PROGRESS",
            "EncryptedExport.EncryptedDescription": "Encrypted.",
            "EncryptedExport.RegularDescription": "Regular.",
            "ExportData.FormatJson": "JSON",
        ]
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, document)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
        return result
    }

    private func drain() {
        let delivered = expectation(description: "main queue drained")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    private func button(_ runtime: LoomRuntime) -> [String: Value] {
        guard case let .record(record)? = runtime.value(of: "button") else { return [:] }
        var result: [String: Value] = [:]
        for (key, value) in record { result[key] = value }
        return result
    }

    private func chat(_ fields: [String: Value]) -> Value {
        var record: [String: Value] = [
            "ready": true, "password": false, "peerTitle": "Lab Chat", "downloadsMedia": true, "phase": "progress",
            "processed": 42, "total": 100, "media": .record(["fraction": 0.05, "name": "photo_1.jpg"]),
        ]
        for (key, value) in fields { record[key] = value }
        return .record(LoomRecord(record))
    }

    private func full(_ fields: [String: Value]) -> Value {
        var record: [String: Value] = ["ready": true, "phase": "preparing", "password": false, "downloadsMedia": true, "failed": .list([])]
        for (key, value) in fields { record[key] = value }
        return .record(LoomRecord(record))
    }

    func testChatProgressShowsTheExportAndClosesWhenItEnds() throws {
        let calls = Calls()
        let (runtime, document) = try screen("chat.export.progress", calls)
        XCTAssertEqual(document.meta["analytics"], .string("export.chat.progress"))
        XCTAssertEqual(button(runtime)["destructive"], .bool(true))
        XCTAssertEqual(button(runtime)["title"], .string("ChatExport.Cancel"))
        calls.update?(chat([:]))
        XCTAssertNil(element("export_password", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("Lab Chat"))
        XCTAssertTrue(texts(in: runtime).contains("42 of 100 messages (42%)"))
        XCTAssertTrue(texts(in: runtime).contains("photo_1.jpg"))
        calls.update?(chat(["downloadsMedia": .bool(false), "password": .bool(true)]))
        XCTAssertNil(element("media", in: runtime))
        XCTAssertNotNil(element("export_password", in: runtime))
        try tap("export_copy_password", in: runtime)
        XCTAssertEqual(calls.actions, ["copyPassword"])
        calls.update?(chat(["phase": "completed"]))
        calls.update?(chat(["phase": "completed"]))
        XCTAssertEqual(calls.results, [.null])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["copyPassword"])
    }

    func testMessageBarPreservesTheFloatWidthForEveryPercent() throws {
        let calls = Calls()
        let (runtime, _) = try screen("export.account.progress", calls)
        for processed in 0...100 {
            calls.update?(full(["phase": "progress", "peerId": "1", "processed": .int(processed), "total": 100]))
            let messages = try XCTUnwrap(element("messages", in: runtime))
            var widths: [CGFloat] = []
            messages.forEachDescendant { element in
                if let width = element.style.widthPercent { widths.append(width) }
            }
            let percent = Int(Double(processed) / 100 * 100)
            XCTAssertEqual(widths, [CGFloat(max(0.05, Float(percent) / 100))], "processed = \(processed)")
        }
    }

    func testEncryptionPercentAtEachFloatBoundary() throws {
        let calls = Calls()
        let (runtime, _) = try screen("chat.export.progress", calls)
        for percent in 0...100 {
            let fraction = Float(percent) / 100
            for value in [fraction.nextDown, fraction, fraction.nextUp] {
                calls.update?(chat(["phase": "encrypting", "fraction": .double(Double(value))]))
                let expected = max(0, min(100, Int(value * 100)))
                let row = try XCTUnwrap(element("messages", in: runtime))
                XCTAssertEqual(row.style.accessibilityValue, .string("\(max(5, min(99, expected)))%"), "\(value)")
                XCTAssertTrue(texts(in: runtime).contains("Encrypting \(expected)%"), "\(value)")
            }
        }
    }

    func testChatProgressCancelStopsTheExport() throws {
        let calls = Calls()
        let (runtime, _) = try screen("chat.export.progress", calls)
        calls.update?(chat([:]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["cancel"])
        XCTAssertEqual(calls.results, [.null])
    }

    func testAccountProgressStages() throws {
        let calls = Calls()
        let (runtime, document) = try screen("export.account.progress", calls)
        XCTAssertEqual(document.meta["analytics"], .string("export.account.progress"))
        XCTAssertEqual(document.meta["headerContentInset"], .int(56))
        calls.update?(full([:]))
        let overall = try XCTUnwrap(element("overall", in: runtime))
        XCTAssertEqual(overall.style.height, 58)
        XCTAssertEqual(overall.style.padding.top, 16)
        XCTAssertEqual(button(runtime)["destructive"], .bool(true))
        XCTAssertTrue(texts(in: runtime).contains("PROGRESS"))
        XCTAssertNil(element("messages", in: runtime))

        calls.update?(full(["peerId": .string("101"), "phase": "progress", "chatIndex": 3, "chatCount": 10, "processed": 5, "total": 9]))
        _ = runtime.flush()
        drain()
        XCTAssertEqual(calls.peerArgs.last, [.list([.string("101")])])
        calls.updatePeers?(.list([.record(["id": .string("101"), "title": .string("Lab Group"), "avatar": .string("peer:101")])]))
        XCTAssertNil(element("overall", in: runtime))
        XCTAssertNotNil(element("current", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("Lab Group"))
        XCTAssertTrue(texts(in: runtime).contains("3 / 10"))
        XCTAssertTrue(texts(in: runtime).contains("DOWNLOADING FILES"))
        XCTAssertNotNil(element("messages", in: runtime))
        XCTAssertNotNil(element("media", in: runtime))
        calls.update?(full(["peerId": .string("101"), "phase": "progress", "downloadsMedia": .bool(false)]))
        XCTAssertTrue(texts(in: runtime).contains("DOWNLOADING"))
        XCTAssertNil(element("media", in: runtime))

        calls.update?(full(["phase": "completed"]))
        XCTAssertEqual(calls.results, [.null])
    }

    func testAccountProgressFailuresTurnTheButtonIntoOK() throws {
        let calls = Calls()
        let (runtime, _) = try screen("export.account.progress", calls)
        calls.update?(full(["phase": "completed", "failed": .list([.record(["peerId": .string("202"), "reason": .string("Access denied")])])]))
        calls.updatePeers?(.list([.record(["id": .string("202"), "title": .string("Closed Channel"), "avatar": .string("")])]))
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertEqual(button(runtime)["title"], .string("Modal.OK"))
        XCTAssertEqual(button(runtime)["destructive"], .bool(false))
        XCTAssertNotNil(element("failed.202", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("Closed Channel"))
        XCTAssertTrue(texts(in: runtime).contains("Failed"))
        XCTAssertTrue(texts(in: runtime).contains("Access denied"))
        try tap("result", in: runtime)
        XCTAssertEqual(calls.actions, ["showInFinder"])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["showInFinder", "cancel"])
        XCTAssertEqual(calls.results, [.null])

        let other = Calls()
        let (failed, _) = try screen("export.account.progress", other)
        other.update?(full(["failure": "Takeout expired", "phase": "failed"]))
        XCTAssertNotNil(element("failure", in: failed))
        XCTAssertTrue(texts(in: failed).contains("Takeout expired"))
        XCTAssertNil(element("result", in: failed))
        XCTAssertEqual(button(failed)["title"], .string("Modal.OK"))
        XCTAssertTrue(other.results.isEmpty)
    }

    private func settings(_ calls: Calls) throws -> LoomRuntime {
        let (runtime, document) = try screen("export.account", calls, state: [
            "folder": .null,
            "sizes": .list([.int(10), .int(100), .int(-1)]),
            "sections": .list(["personal", "contacts", "stories", "personal_chats", "private_groups"].map { .string($0) }),
        ])
        XCTAssertEqual(document.meta["analytics"], .string("export.account"))
        XCTAssertEqual(document.meta["button"], .string("ChatExport.Export"))
        return runtime
    }

    private func on(_ id: String, _ runtime: LoomRuntime) -> Bool {
        guard case let .list(sections)? = runtime.value(of: "sections") else { return false }
        return sections.contains(.string(id))
    }

    func testAccountSettingsSectionsAndCollapsibles() throws {
        let calls = Calls()
        let runtime = try settings(calls)
        XCTAssertTrue(on("personal", runtime))
        try tap("personal", in: runtime)
        XCTAssertFalse(on("personal", runtime))
        try tap("sessions", in: runtime)
        XCTAssertTrue(on("sessions", runtime))

        XCTAssertTrue(texts(in: runtime).contains("2/6"))
        XCTAssertNil(element("bot_chats", in: runtime))
        try tap("chats", in: runtime)
        XCTAssertNotNil(element("bot_chats", in: runtime))
        try tap("bot_chats", in: runtime)
        XCTAssertTrue(texts(in: runtime).contains("3/6"))
        try tap("chats_all", in: runtime)
        XCTAssertTrue(texts(in: runtime).contains("0/6"))
        try tap("chats_all", in: runtime)
        XCTAssertTrue(texts(in: runtime).contains("6/6"))

        XCTAssertTrue(texts(in: runtime).contains("7/7"))
        try tap("media", in: runtime)
        try tap("_id_export_photos", in: runtime)
        XCTAssertTrue(texts(in: runtime).contains("6/7"))
        try tap("media_all", in: runtime)
        XCTAssertTrue(texts(in: runtime).contains("0/7"))
        try tap("media_all", in: runtime)
        XCTAssertTrue(texts(in: runtime).contains("7/7"))
    }

    func testAccountSettingsMenusFolderAndStart() throws {
        let calls = Calls()
        let runtime = try settings(calls)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.shakes, ["folder"])
        XCTAssertTrue(calls.starts.isEmpty)

        XCTAssertTrue(runtime.handle("select", [.string("size")]))
        XCTAssertEqual(calls.menus.last?.0, "sizePicked")
        XCTAssertTrue(runtime.handle("sizePicked", [.int(-1)]))
        XCTAssertTrue(runtime.handle("select", [.string("format")]))
        XCTAssertEqual(calls.menus.last?.0, "formatPicked")
        XCTAssertTrue(runtime.handle("formatPicked", [.int(1)]))
        XCTAssertTrue(texts(in: runtime).contains("JSON"))
        try tap("folder", in: runtime)
        drain()
        XCTAssertTrue(texts(in: runtime).contains("Exports"))
        XCTAssertTrue(texts(in: runtime).contains("/Users/lab/Exports"))
        XCTAssertTrue(texts(in: runtime).contains("Encrypted."))
        try tap("encrypted", in: runtime)
        XCTAssertTrue(texts(in: runtime).contains("Regular."))
        try tap("media", in: runtime)
        try tap("_id_export_files", in: runtime)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.starts.count, 1)
        let args = calls.starts[0]
        XCTAssertEqual(args[0], .list(["personal", "contacts", "stories", "personal_chats", "private_groups"].map { .string($0) }))
        XCTAssertEqual(args[1], .list(["_id_export_photos", "_id_export_video_files", "_id_export_voice", "_id_export_video_messages", "_id_export_stickers", "_id_export_gifs"].map { .string($0) }))
        XCTAssertEqual(args[2], .int(-1))
        XCTAssertEqual(args[3], .string("/Users/lab/Exports"))
        XCTAssertEqual(args[4], .int(1))
        XCTAssertEqual(args[5], .bool(false))
        XCTAssertTrue(calls.results.isEmpty)
        try XCTUnwrap(calls.startCall).send("started", [])
        drain()
        XCTAssertEqual(calls.results, [.null])
    }
}
