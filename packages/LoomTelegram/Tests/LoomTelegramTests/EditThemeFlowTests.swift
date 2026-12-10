import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class EditThemeFlowTests: XCTestCase {
    private final class Editor {
        let runtime: LoomRuntime
        var calls: [String: [[Value]]] = [:]
        var replies: [String: LoomCall] = [:]
        var data: [String: Value] = [
            "ready": .bool(true),
            "title": .string("Evening Theme"),
            "slug": .string("evening"),
            "linkPrefix": .string("t.me/"),
            "hasFile": .bool(false),
            "revision": .int(0),
            "dark": .bool(false)
        ]
        var updateData: ((Value) -> Void)?
        var checks: [String: (Value) -> Void] = [:]
        var cancelledChecks: [String] = []
        var incomingPreviewText: String?

        init() throws {
            let libraries = LoomTelegramLibraries.registry()
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/appearance.edittheme.loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
            libraries.implementSource("editTheme.state") { [weak self] _, _, update in
                guard let self else { return {} }
                updateData = update
                update(.record(data))
                return {}
            }
            libraries.implementSource("editTheme.preparePreview") { [weak self] args, _, update in
                if case let .record(copy) = args[0] {
                    self?.incomingPreviewText = copy["incoming"]?.asString
                }
                update(.bool(!args[0].isNull))
                return {}
            }
            libraries.implementSource("editTheme.checkSlug") { [weak self] args, _, update in
                guard let self, let slug = args.first?.asString else {
                    update(.null)
                    return {}
                }
                checks[slug] = update
                update(.null)
                return { [weak self] in self?.cancelledChecks.append(slug) }
            }
            for name in ["editTheme.choosePalette", "editTheme.save", "ui.shake", "ui.info", "ui.done"] {
                libraries.implementAction(name) { [weak self] args, call in
                    self?.calls[name, default: []].append(args)
                    if name.hasPrefix("editTheme.") { self?.replies[args[0].text] = call }
                }
            }
            runtime.libraries = libraries
            runtime.activateSources()
            flush()
        }

        func flush() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            _ = runtime.flush()
        }

        func field(_ key: String, in slot: String) -> Value? {
            guard case let .record(record)? = runtime.value(of: slot) else { return nil }
            return record[key]
        }

        func find(_ id: String, in element: Element? = nil) -> Element? {
            guard let element = element ?? runtime.root else { return nil }
            if element.style.id == id { return element }
            return element.children.lazy.compactMap { self.find(id, in: $0) }.first
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(find(id))
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            flush()
        }

        func edit(_ field: String, _ value: String) throws {
            let input = try XCTUnwrap(find("input_" + field))
            runtime.writeBinding(input, .string(value))
            flush()
        }

        func save() {
            XCTAssertTrue(runtime.handle("primary"))
            flush()
        }

        func reply(_ event: String, _ result: String) throws {
            let call = try XCTUnwrap(replies.removeValue(forKey: event))
            call.send(event, [.string(result)])
            flush()
        }

        func slugCheck(_ slug: String, _ status: String) throws {
            let update = try XCTUnwrap(checks[slug])
            update(.record(["slug": .string(slug), "status": .string(status)]))
            flush()
        }
    }

    func testOpensWithCloudValuesAndLivePreviewRows() throws {
        let editor = try Editor()
        XCTAssertEqual(editor.find("input_title")?.style.text, "Evening Theme")
        let slug = try XCTUnwrap(editor.find("input_slug"))
        XCTAssertEqual(slug.style.text, "evening")
        XCTAssertEqual(slug.style.prefix, "t.me/addtheme/")
        XCTAssertEqual(slug.style.limit, 64 - "t.me/addtheme/".utf16.count)
        XCTAssertEqual(editor.find("editorPreview")?.kind, .media)
        XCTAssertEqual(editor.find("editorPreview")?.style.image, "editThemePreview:0")
        XCTAssertEqual(editor.runtime.document.meta["headerContentInset"], .int(56))
        XCTAssertEqual(editor.runtime.document.meta["headerActive"], .bool(true))
        XCTAssertEqual(editor.runtime.document.meta["modalBackground"], .string("card"))
        let uploadFile = try XCTUnwrap(editor.find("uploadFile"))
        XCTAssertEqual(uploadFile.style.padding.leading, 20)
        XCTAssertEqual(uploadFile.style.padding.trailing, 20)
        XCTAssertTrue(editor.checks.isEmpty)
    }

    func testRejectsEmptyTitleAndShortSlugThenSavesWithoutASlug() throws {
        let editor = try Editor()
        try editor.edit("title", "")
        try editor.edit("slug", "four")
        try editor.tap("input_title")
        XCTAssertEqual(editor.calls["ui.shake"], [[.string("input_title")], [.string("input_slug")]])
        XCTAssertNil(editor.calls["editTheme.save"])
        XCTAssertTrue(editor.checks.isEmpty)

        try editor.edit("title", "New Theme")
        try editor.edit("slug", "")
        editor.save()
        editor.save()
        XCTAssertEqual(editor.calls["editTheme.save"], [[.string("saved"), .string("New Theme"), .string("")]])
        try editor.reply("saved", "saved")
        XCTAssertEqual(editor.calls["ui.done"]?.count, 1)
        XCTAssertEqual(editor.runtime.value(of: "operation"), .string(""))
    }

    func testTitleShowsTheLegacyRemainingCountNearTheLimit() throws {
        let editor = try Editor()
        try editor.edit("title", String(repeating: "a", count: 83))
        XCTAssertNil(editor.find("name_counter"))
        try editor.edit("title", String(repeating: "a", count: 84))
        XCTAssertEqual(editor.find("name_counter")?.style.text, "44")
        try editor.edit("title", String(repeating: "a", count: 128))
        XCTAssertNil(editor.find("name_counter"))
        try editor.edit("title", String(repeating: "a", count: 129))
        XCTAssertEqual(editor.find("name_counter")?.style.text, "-1")
    }

    func testSlugChecksIgnoreStaleResultsAndSkipUnchangedSlug() throws {
        let editor = try Editor()
        try editor.edit("slug", "other-theme")
        try editor.slugCheck("other-theme", "taken")
        XCTAssertEqual(editor.field("status", in: "check"), .string("taken"))

        try editor.edit("slug", "different-theme")
        XCTAssertEqual(editor.cancelledChecks, ["other-theme"])
        try editor.slugCheck("other-theme", "invalid")
        XCTAssertNil(editor.find("slug_error"))
        try editor.slugCheck("different-theme", "invalid")
        XCTAssertEqual(editor.find("slug_error")?.style.text, "EditTheme.SlugError.Format")

        try editor.edit("slug", "evening")
        XCTAssertEqual(editor.cancelledChecks, ["other-theme", "different-theme"])
        XCTAssertNil(editor.checks["evening"])
        XCTAssertEqual(editor.runtime.value(of: "query"), .null)
    }

    func testPaletteResultRefreshesPreviewWithoutDisplayingThePathOrReseedingDraft() throws {
        let editor = try Editor()
        let previewKey = "AppearanceSettings.ChatPreview.FirstText"
        XCTAssertEqual(editor.incomingPreviewText, previewKey)
        editor.runtime.environment = DefaultEnvironment(strings: [previewKey: "Updated translation"])
        editor.runtime.refreshEnvironment()
        editor.flush()
        XCTAssertEqual(editor.incomingPreviewText, previewKey)
        try editor.edit("title", "")
        try editor.edit("slug", "custom")
        try editor.tap("uploadFile")
        try editor.tap("uploadFile")
        XCTAssertEqual(editor.calls["editTheme.choosePalette"], [[.string("palettePicked")]])
        editor.data["revision"] = .int(1)
        editor.data["path"] = .string("/Themes/Evening.palette")
        try XCTUnwrap(editor.updateData)(.record(editor.data))
        try editor.reply("palettePicked", "applied")
        XCTAssertEqual(editor.find("editorPreview")?.style.image, "editThemePreview:1")
        XCTAssertEqual(editor.incomingPreviewText, "Updated translation")
        func texts(in element: Element) -> [String] {
            (element.kind == .text ? [element.style.text] : []) + element.children.flatMap { texts(in: $0) }
        }
        XCTAssertEqual(texts(in: try XCTUnwrap(editor.find("uploadFile"))), ["EditTheme.SelectFile"])
        XCTAssertEqual(editor.runtime.value(of: "title"), .string(""))
        XCTAssertEqual(editor.runtime.value(of: "slug"), .string("custom"))
    }

    func testPaletteCancellationAndFailureLeaveEditorOpen() throws {
        let editor = try Editor()
        try editor.tap("uploadFile")
        try editor.reply("palettePicked", "cancelled")
        XCTAssertNil(editor.calls["ui.info"])
        XCTAssertEqual(editor.runtime.value(of: "operation"), .string(""))

        try editor.tap("uploadFile")
        try editor.reply("palettePicked", "generic")
        XCTAssertEqual(editor.calls["ui.info"], [[.string("UnknownError")]])
        XCTAssertEqual(editor.find("editorPreview")?.style.image, "editThemePreview:0")
        XCTAssertNil(editor.calls["ui.done"])
    }

    func testSaveErrorsShakeSlugAndAllowRetry() throws {
        let editor = try Editor()
        try editor.edit("slug", "custom")
        editor.save()
        XCTAssertEqual(editor.cancelledChecks, ["custom"])
        try editor.reply("saved", "taken")
        XCTAssertEqual(editor.runtime.value(of: "saveError"), .string("occupied"))
        XCTAssertEqual(editor.calls["ui.shake"], [[.string("input_slug")]])

        try editor.edit("slug", "retry")
        XCTAssertEqual(editor.runtime.value(of: "saveError"), .string(""))
        editor.save()
        try editor.reply("saved", "invalid")
        XCTAssertEqual(editor.runtime.value(of: "saveError"), .string("invalid"))
        XCTAssertEqual(editor.calls["ui.shake"]?.count, 2)

        editor.save()
        try editor.reply("saved", "generic")
        XCTAssertEqual(editor.calls["ui.info"], [[.string("UnknownError")]])
        XCTAssertNil(editor.calls["ui.done"])
        XCTAssertEqual(editor.runtime.value(of: "operation"), .string(""))
    }
}
