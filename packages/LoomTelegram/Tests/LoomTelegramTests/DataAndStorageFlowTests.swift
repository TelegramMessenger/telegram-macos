import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class DataAndStorageFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("DataUsageUI/Sources/DataUsageUI/Loom/settings.data_storage.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private static func state(autoDownload: Bool = true, reset: Bool = true, sensitive: Bool? = nil) -> Value {
        func category(_ enabled: Bool, size: String = "") -> Value {
            .record(["privateChats": .bool(enabled), "groups": .bool(enabled), "channels": .bool(enabled), "size": .string(size)])
        }
        return .record(["ready": .bool(true), "storage": .string("2 GB"), "network": .string(""), "autoDownload": .bool(autoDownload), "photo": category(true), "video": category(true, size: "10 MB"), "file": category(false), "resetEnabled": .bool(reset), "folder": .string("~/Downloads"), "autoSave": .bool(true), "autoplayGifs": .bool(true), "autoplayVideos": .bool(false), "proxy": .string("disabled"), "canSensitive": .bool(sensitive != nil), "sensitive": .bool(sensitive ?? false), "exportTitle": .string("Export"), "exportInfo": .string("Info")])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var pushSpeech: ((Value) -> Void)?
        var confirm: (() -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init(speechInitiallyReady: Bool = true) {
            libraries.implementSource("dataStorage.state") { [unowned self] _, _, update in
                self.push = update
                return { self.push = nil }
            }
            libraries.implementSource("dataStorage.speech") { [unowned self] _, _, update in
                self.pushSpeech = update
                if speechInitiallyReady {
                    update(.record(["ready": .bool(true), "available": .bool(false)]))
                }
                return { self.pushSpeech = nil }
            }
            for name in ["refreshUsage", "open", "openCategory", "setAutoDownload", "reset", "selectFolder", "setAutoSave", "setAutoplayGifs", "setAutoplayVideos", "setSensitive",
                         "refreshSpeech", "setSpeechAutoDetect", "setSpeechVoice", "setSpeechLanguage", "downloadSpeechModel", "deleteSpeechModels"] {
                libraries.implementAction("dataStorage." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("ui.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + args[2].text)
                self.confirm = { call.send(args[0].text, []) }
            }
            libraries.implementAction("ui.reveal") { [unowned self] args, _ in self.calls.append("reveal " + args[0].text) }
        }
    }

    private func runtime(_ h: Harness, focus: String = "") throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["commandBackKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        let runtime = LoomRuntime(document: doc, environment: try EnglishFlowEnvironment(), initialState: ["focus": .string(focus)], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func pump(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testWaitsForSettingsAndSpeechBeforeShowingRows() throws {
        for speechFirst in [false, true] {
            let h = Harness(speechInitiallyReady: false)
            let runtime = try runtime(h)
            let preferences = Self.state()
            let speech: Value = .record(["ready": .bool(true), "available": .bool(false)])
            XCTAssertEqual(runtime.document.meta["ready"], .string("loaded"))
            XCTAssertEqual(runtime.document.meta["readyWithoutTimeout"], .bool(true))
            XCTAssertTrue(ids(runtime).isEmpty)

            if speechFirst { h.pushSpeech?(speech) } else { h.push?(preferences) }
            pump(runtime)
            XCTAssertTrue(ids(runtime).isEmpty)
            XCTAssertEqual(runtime.value(of: "loaded"), .bool(false))

            if speechFirst { h.push?(preferences) } else { h.pushSpeech?(speech) }
            pump(runtime)
            XCTAssertEqual(runtime.value(of: "loaded"), .bool(true))
            XCTAssertEqual(ids(runtime), ["storage", "network", "autoDownload", "photo", "video", "file", "reset", "folder", "autoSave", "autoplayGifs", "autoplayVideos", "proxy", "export"])
        }
    }

    func testRowsAndActions() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state())
        XCTAssertEqual(ids(runtime), ["storage", "network", "autoDownload", "photo", "video", "file", "reset", "folder", "autoSave", "autoplayGifs", "autoplayVideos", "proxy", "export"])
        for description in ["On for all chats", "Up to 10 MB for all chats", "Off for all chats"] {
            let label = try XCTUnwrap(elements(runtime, { $0.kind == .text && $0.style.text == description }).first)
            XCTAssertEqual(label.style.foreground, .token("secondary"))
        }
        for id in ["storage", "network", "autoDownload", "video", "folder", "autoplayGifs", "autoplayVideos", "proxy", "export"] {
            try tap(runtime, id)
        }
        pump(runtime)
        XCTAssertEqual(h.calls, ["open storage", "open network", "setAutoDownload false", "openCategory video", "selectFolder", "setAutoplayGifs false", "setAutoplayVideos true", "open proxy", "open export"])
        h.calls = []
        try tap(runtime, "reset")
        pump(runtime)
        try XCTUnwrap(h.confirm)()
        pump(runtime)
        XCTAssertEqual(h.calls, ["confirm Undo all custom auto-download settings.", "reset"])
    }

    func testDisabledCategoriesAndSensitive() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(autoDownload: false, reset: false, sensitive: false))
        XCTAssertTrue(ids(runtime).contains("sensitive"))
        try tap(runtime, "photo")
        try tap(runtime, "reset")
        try tap(runtime, "sensitive")
        pump(runtime)
        XCTAssertEqual(h.calls, ["setSensitive true"])
    }

    func testRevealsOnceAndRefreshesOnEveryAppearance() throws {
        let h = Harness()
        let runtime = try runtime(h, focus: "reset")
        h.push?(Self.state())
        _ = runtime.handle("appear")
        pump(runtime)
        XCTAssertEqual(h.calls, ["reveal reset"])
        h.calls = []
        _ = runtime.handle("willAppear")
        pump(runtime)
        _ = runtime.handle("willAppear")
        pump(runtime)
        XCTAssertEqual(h.calls, ["refreshUsage", "refreshSpeech", "refreshUsage", "refreshSpeech"])
    }

    func testSpeechSettingsFollowCatalogAndRequireConfirmationToDelete() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state())
        XCTAssertFalse(ids(runtime).contains("speechAutoDetect"))

        let english: Value = .record([
            "id": .string("speechLanguage.en"), "language": .string("en"), "name": .string("English"),
            "size": .string(""), "selected": .bool(true), "installed": .bool(false),
        ])
        let polish: Value = .record([
            "id": .string("speechLanguage.pl"), "language": .string("pl"), "name": .string("Polish"),
            "size": .string(""), "selected": .bool(false), "installed": .bool(true),
        ])
        let download: Value = .record([
            "id": .string("speechDownload.en"), "language": .string("en"), "name": .string("English"), "download": .bool(true),
        ])
        h.pushSpeech?(.record([
            "available": .bool(true), "autoDetect": .bool(true), "voice": .bool(true),
            "canDeselect": .bool(false), "hasModels": .bool(true), "rows": .list([english, polish]),
        ]))
        XCTAssertEqual(Array(ids(runtime).suffix(5)), ["speechAutoDetect", "speechVoice", "speechLanguage.en", "speechLanguage.pl", "deleteSpeechModels"])
        try tap(runtime, "speechAutoDetect")
        try tap(runtime, "speechVoice")
        try tap(runtime, "speechLanguage.pl")
        try tap(runtime, "speechLanguage.en")
        pump(runtime)
        XCTAssertEqual(h.calls, ["setSpeechAutoDetect false", "setSpeechVoice false", "downloadSpeechModel en"])

        h.calls = []
        h.pushSpeech?(.record([
            "available": .bool(true), "autoDetect": .bool(false), "voice": .bool(false),
            "canDeselect": .bool(false), "hasModels": .bool(true), "rows": .list([english, download, polish]),
        ]))
        try tap(runtime, "speechLanguage.en")
        try tap(runtime, "speechLanguage.pl")
        try tap(runtime, "speechDownload.en")
        try tap(runtime, "deleteSpeechModels")
        pump(runtime)
        XCTAssertEqual(h.calls, ["setSpeechLanguage pl true", "downloadSpeechModel en", "confirm "])
        try XCTUnwrap(h.confirm)()
        pump(runtime)
        XCTAssertEqual(h.calls.last, "deleteSpeechModels")

        h.pushSpeech?(.record(["available": .bool(false)]))
        XCTAssertFalse(ids(runtime).contains("speechAutoDetect"))
        XCTAssertFalse(ids(runtime).contains("deleteSpeechModels"))
    }
}
