import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (S-208):
// - Entry points: showRichTextEditor(morphSource:) seeds from the stored rich draft (consumed) or the composer text (``` fences parsed, composer cleared); seeding:/refetching:/editing: variants; editing passes isEditing + onDeleteMessage and edits via requestEditMessage (unknownError toast on failure); app side, RichTextEditorLoomLibrary.swift
// - Toolbar: close, AI (hidden in secret chats), format/list/quote/table/attach (attach hidden in secret chats), link, emoji, send; asserted (the non-premium star badges on list/table/AI have no id, not asserted)
// - Format/list/quote/table/attach menus with premium locks and in-table disabling; app side (EditorSession menus, copied verbatim)
// - Link prompt (skipped on a structural table selection), emoji picker, editor context menu, media pickers and tile menus; app side (static helpers, copied verbatim)
// - Keyboard: Cmd+B/I/U, Shift+Cmd+M/X/P, Cmd+Z, Shift+Cmd+Z; app side (RichTextEditorCanvasContainer)
// - Return/Shift-Return reach the editor instead of the modal; other keys pass; asserted
// - Escape during an IME composition is consumed by the editor and keeps the modal open; asserted
// - Close/Escape/click outside: non-premium content needing premium asks Discard Changes (header/text/OK); confirming discards the draft (.empty); otherwise cancel hands the draft back to the composer; asserted
// - Premium toast under the toolbar for non-premium users when content needs premium (send vs edit wording, reserve pushes the canvas); its link opens premium boarding; hidden for premium users and secret chats; asserted
// - Send lock badge while content needs premium; app side status source
// - AI: non-premium shows AiPremiumRequired with Learn More -> premium boarding; premium opens the AI modal (selection -> translate/style, none -> compose); asserted
// - Send: empty -> EmptyMessage notice; empty while editing -> delete the message and close; secret chat + rich -> fallback confirm (SendFormattedText / SecretChatFormattedTextInfo / Send) or SecretChatEmptyDraft info; non-premium rich -> Send/Edit Without Formatting confirm with Remove Formatting checked: checked strips formatting, unchecked opens premium; otherwise direct delivery; asserted
// - Each confirmation commits only once (pending snapshot is cleared); asserted
// - Send menu (silent/schedule) only when the caller supplies menu items, guarded by unchanged content; asserted
// - Delivery: silent adds muted attribute, schedule adds OutgoingScheduleInfo, scheduled chats ask the date first, closes without morph; app side (EditorSession.deliver)
// - Autosave the draft 0.5 s after edits and on flushDraft, never while content needs premium; app side
// - Formula modal: live preview (placeholder / invalid / rendered), Apply and Return hand back the trimmed LaTeX (blank clears); asserted
// - Code language modal: OK and Return hand back the typed language (blank clears); asserted
// - Button editor: URL validated (shake), copy text free, user profile needs a picked user (shake), stale picks ignored, switching action resets text/user and cancels the picker, same action keeps them, style choices (no Link for button rows), Delete only for existing buttons, Return on a field submits; asserted

final class RichTextEditorFlowTests: XCTestCase {
    private func loadScreen(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func compile(_ name: String, libraries: LoomLibraries) throws -> Document {
        let source = try loadScreen(name)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func drain(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        _ = runtime.flush()
    }

    private func tap(_ id: String, in runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) throws {
        let target = try XCTUnwrap(element(id, in: runtime), "missing element \(id)", file: file, line: line)
        let action = try XCTUnwrap(target.style.onTap, "element \(id) has no onTap", file: file, line: line)
        runtime.perform(action: action, on: target)
        drain(runtime)
    }

    private func openMenu(_ id: String, in runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) throws {
        let target = try XCTUnwrap(element(id, in: runtime), "missing element \(id)", file: file, line: line)
        let action = try XCTUnwrap(target.style.onMenu, "element \(id) has no onMenu", file: file, line: line)
        runtime.perform(action: action, on: target)
        drain(runtime)
    }

    private func input(_ id: String, text: String, in runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) throws {
        let field = try XCTUnwrap(element(id, in: runtime), "missing field \(id)", file: file, line: line)
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    private func submit(_ id: String, in runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) throws {
        let field = try XCTUnwrap(element(id, in: runtime), "missing field \(id)", file: file, line: line)
        runtime.perform(action: try XCTUnwrap(field.style.onTap, file: file, line: line), on: field)
        _ = runtime.flush()
    }

    private func primary(_ runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(runtime.handle("primary"), file: file, line: line)
        _ = runtime.flush()
    }

    private final class EditorCalls {
        var statusUpdate: ((Value) -> Void)?
        var menus: [String] = []
        var openedLink = 0
        var openedEmoji: [String] = []
        var openedAI = 0
        var openedPremium = 0
        var returned = 0
        var passed = 0
        var cancels: [Bool] = []
        var deletes = 0
        var commits: [(Int, String)] = []
        var alerts: [(String, String, String)] = []
        var infos: [String] = []
        var confirms: [(String, String, String, String)] = []
        var confirmOptions: [(String, String, String, String, String, Bool)] = []
        var composeEscapes = false
        var sendReply: (Int, String) = (1, "direct")
        var sendMenuCalls: [(String, String)] = []
        var sendMenuReply: (Int, String)?
        var lastCall: LoomCall?
    }

    private func editorScreen(_ calls: EditorCalls, state: [String: Value] = [:]) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("richTextEditor.status") { _, _, update in
            calls.statusUpdate = update
            return { calls.statusUpdate = nil }
        }
        libraries.implement("richTextEditor.toastReserve") { args in
            let editing = args.count > 1 && args[1].isTruthy
            return .int(editing ? 43 : 41)
        }
        libraries.implementAction("richTextEditor.prepareSend") { args, call in
            calls.lastCall = call
            call.send(args[0].text, [.int(calls.sendReply.0), .string(calls.sendReply.1)])
        }
        libraries.implementAction("richTextEditor.showSendMenu") { args, call in
            calls.lastCall = call
            calls.sendMenuCalls.append((args[0].text, args[1].text))
            if let reply = calls.sendMenuReply {
                call.send(args[0].text, [.int(reply.0), .string(reply.1)])
            }
        }
        libraries.implementAction("richTextEditor.commitSend") { args, _ in
            calls.commits.append((args[0].asInt ?? -1, args[1].text))
        }
        libraries.implementAction("richTextEditor.deleteMessage") { _, _ in calls.deletes += 1 }
        libraries.implementAction("richTextEditor.cancel") { args, _ in calls.cancels.append(args[0].isTruthy) }
        libraries.implementAction("richTextEditor.handleClose") { args, call in
            calls.lastCall = call
            if !calls.composeEscapes {
                call.send(args[0].text, [])
            }
        }
        libraries.implementAction("richTextEditor.handleReturn") { _, _ in calls.returned += 1 }
        libraries.implementAction("richTextEditor.showMenu") { args, _ in calls.menus.append(args[0].text) }
        libraries.implementAction("richTextEditor.openLink") { _, _ in calls.openedLink += 1 }
        libraries.implementAction("richTextEditor.openEmoji") { args, _ in calls.openedEmoji.append(args[0].text) }
        libraries.implementAction("richTextEditor.openAI") { _, _ in calls.openedAI += 1 }
        libraries.implementAction("richTextEditor.openPremium") { _, _ in calls.openedPremium += 1 }
        libraries.implementAction("ui.pass") { _, _ in calls.passed += 1 }
        libraries.implementAction("ui.alert") { args, call in
            calls.lastCall = call
            calls.alerts.append((args[0].text, args.count > 1 ? args[1].text : "", args.count > 2 ? args[2].text : ""))
        }
        libraries.implementAction("ui.info") { args, _ in calls.infos.append(args[0].text) }
        libraries.implementAction("ui.confirm") { args, call in
            calls.lastCall = call
            calls.confirms.append((args[0].text, args[1].text, args[2].text, args[3].text))
        }
        libraries.implementAction("ui.confirmOption") { args, call in
            calls.lastCall = call
            calls.confirmOptions.append((args[0].text, args[1].text, args[2].text, args[3].text, args.count > 4 ? args[4].text : "", args.count > 5 && args[5].isTruthy))
        }
        let doc = try compile("chat.rich_editor", libraries: libraries)
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["width"], .int(560))
        XCTAssertEqual(doc.meta["acceptsFocus"], .bool(false))
        XCTAssertEqual(doc.meta["analytics"], .string("chat.rich_editor"))
        let runtime = LoomRuntime(document: doc, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testEditorToolbarAndSecretChatVisibility() throws {
        let calls = EditorCalls()
        let regular = try editorScreen(calls, state: ["isPremium": .bool(true), "isSecretChat": .bool(false)])
        XCTAssertNotNil(element("ai", in: regular))
        XCTAssertNotNil(element("attach", in: regular))
        try tap("format", in: regular)
        try tap("list", in: regular)
        try tap("quote", in: regular)
        try tap("table", in: regular)
        try tap("attach", in: regular)
        try tap("link", in: regular)
        try tap("emoji", in: regular)
        try tap("ai", in: regular)
        XCTAssertEqual(calls.menus, ["format", "list", "quote", "table", "attach"])
        XCTAssertEqual(calls.openedLink, 1)
        XCTAssertEqual(calls.openedEmoji, ["emoji"])
        XCTAssertEqual(calls.openedAI, 1)

        let secret = try editorScreen(EditorCalls(), state: ["isPremium": .bool(true), "isSecretChat": .bool(true)])
        XCTAssertNil(element("ai", in: secret))
        XCTAssertNil(element("attach", in: secret))
        XCTAssertNotNil(element("format", in: secret))
        XCTAssertNotNil(element("send", in: secret))
    }

    func testEditorReturnKeyAndCloseWithIMECompositionAndDiscard() throws {
        let calls = EditorCalls()
        let runtime = try editorScreen(calls, state: ["isPremium": .bool(false), "isSecretChat": .bool(false)])

        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(runtime.handle("key", [.string("tab")]))
        XCTAssertEqual(calls.returned, 1)
        XCTAssertEqual(calls.passed, 1)

        calls.composeEscapes = true
        XCTAssertTrue(runtime.handle("close"))
        drain(runtime)
        XCTAssertEqual(calls.cancels, [])
        XCTAssertTrue(calls.confirms.isEmpty)

        calls.composeEscapes = false
        XCTAssertTrue(runtime.handle("close"))
        drain(runtime)
        XCTAssertEqual(calls.cancels, [false])

        calls.statusUpdate?(.record(["contentHeight": .int(180), "needsPremium": .bool(true)]))
        XCTAssertNotNil(element("premiumToast", in: runtime))
        XCTAssertEqual(element("editor", in: runtime)?.style.image, "richTextEditor.canvas:103")

        try tap("close", in: runtime)
        XCTAssertEqual(calls.confirms.count, 1)
        XCTAssertEqual(calls.confirms[0].0, "confirmDiscard")
        XCTAssertEqual(calls.confirms[0].1, "MediaSender.DiscardChanges.Header")
        XCTAssertEqual(calls.confirms[0].2, "MediaSender.DiscardChanges.Text")
        XCTAssertEqual(calls.confirms[0].3, "MediaSender.DiscardChanges.OK")
        XCTAssertTrue(runtime.handle("confirmDiscard"))
        XCTAssertEqual(calls.cancels, [false, true])

        XCTAssertTrue(runtime.handle("close"))
        drain(runtime)
        XCTAssertEqual(calls.confirms.count, 2)
        XCTAssertEqual(calls.confirms[1].0, "confirmDiscard")
        XCTAssertEqual(calls.cancels, [false, true])
    }

    func testEditorPremiumAndSecretHideToastAndSendDirect() throws {
        let calls = EditorCalls()
        let premium = try editorScreen(calls, state: ["isPremium": .bool(true), "isSecretChat": .bool(false), "hasSendMenu": .bool(false)])
        calls.statusUpdate?(.record(["contentHeight": .int(400), "needsPremium": .bool(true)]))
        XCTAssertNil(element("premiumToast", in: premium))
        XCTAssertEqual(element("editor", in: premium)?.style.image, "richTextEditor.canvas:62")

        try tap("ai", in: premium)
        XCTAssertEqual(calls.openedAI, 1)
        XCTAssertTrue(calls.alerts.isEmpty)

        try openMenu("send", in: premium)
        XCTAssertTrue(calls.sendMenuCalls.isEmpty)

        calls.sendReply = (5, "direct")
        try tap("send", in: premium)
        XCTAssertEqual(calls.commits.count, 1)
        XCTAssertEqual(calls.commits.last?.0, 5)
        XCTAssertEqual(calls.commits.last?.1, "direct")

        calls.sendReply = (0, "ignore")
        try tap("send", in: premium)
        XCTAssertEqual(calls.commits.count, 1)
        XCTAssertTrue(calls.alerts.isEmpty)
        XCTAssertTrue(calls.confirms.isEmpty)
        XCTAssertTrue(calls.confirmOptions.isEmpty)

        let secretCalls = EditorCalls()
        let secret = try editorScreen(secretCalls, state: ["isPremium": .bool(false), "isSecretChat": .bool(true)])
        secretCalls.statusUpdate?(.record(["contentHeight": .int(100), "needsPremium": .bool(true)]))
        XCTAssertNil(element("premiumToast", in: secret))
        XCTAssertEqual(element("editor", in: secret)?.style.image, "richTextEditor.canvas:62")
    }

    func testEditorSendPathsAndNonPremiumAI() throws {
        let calls = EditorCalls()
        let runtime = try editorScreen(calls, state: ["isPremium": .bool(false), "isEditing": .bool(true), "hasSendMenu": .bool(true)])

        calls.statusUpdate?(.record(["contentHeight": .int(120), "needsPremium": .bool(true)]))
        XCTAssertNotNil(element("premiumToast", in: runtime))
        XCTAssertEqual(element("editor", in: runtime)?.style.image, "richTextEditor.canvas:105")
        calls.statusUpdate?(.record(["contentHeight": .int(120), "needsPremium": .bool(false)]))
        XCTAssertNil(element("premiumToast", in: runtime))

        try tap("ai", in: runtime)
        XCTAssertEqual(calls.alerts.count, 1)
        XCTAssertEqual(calls.alerts[0].0, "RichTextEditorWindow.AiPremiumRequired")
        XCTAssertEqual(calls.alerts[0].1, "Alert.LearnMore")
        XCTAssertTrue(runtime.handle("openPremium"))
        XCTAssertEqual(calls.openedPremium, 1)

        calls.sendReply = (0, "empty")
        try tap("send", in: runtime)
        XCTAssertEqual(calls.alerts.last?.0, "RichTextEditorWindow.EmptyMessage")

        calls.sendReply = (0, "delete")
        try tap("send", in: runtime)
        XCTAssertEqual(calls.deletes, 1)

        calls.sendReply = (0, "secretEmpty")
        try tap("send", in: runtime)
        XCTAssertEqual(calls.infos, ["RichText.EditorWindowController.SecretChatEmptyDraft"])

        calls.sendReply = (4, "secretFallback")
        try tap("send", in: runtime)
        XCTAssertEqual(calls.confirms.last?.0, "confirmSecretSend")
        XCTAssertEqual(calls.confirms.last?.1, "RichText.EditorWindowController.SendFormattedText")
        XCTAssertEqual(calls.confirms.last?.2, "RichText.EditorWindowController.SecretChatFormattedTextInfo")
        XCTAssertEqual(calls.confirms.last?.3, "Modal.Send")
        XCTAssertTrue(calls.commits.isEmpty)
        XCTAssertTrue(runtime.handle("confirmSecretSend"))
        XCTAssertEqual(calls.commits.last?.0, 4)
        XCTAssertEqual(calls.commits.last?.1, "secretFallback")
        _ = runtime.handle("confirmSecretSend")
        _ = runtime.flush()
        XCTAssertEqual(calls.commits.count, 1)

        calls.sendReply = (7, "needsPremium")
        try tap("send", in: runtime)
        XCTAssertEqual(calls.confirmOptions.count, 1)
        XCTAssertEqual(calls.confirmOptions[0].0, "confirmPremiumSend")
        XCTAssertEqual(calls.confirmOptions[0].1, "RichTextEditorWindow.RichFormattingRequiresPremium")
        XCTAssertEqual(calls.confirmOptions[0].2, "RichTextEditorWindow.Edit")
        XCTAssertEqual(calls.confirmOptions[0].3, "RichTextEditorWindow.RemoveFormatting")
        XCTAssertEqual(calls.confirmOptions[0].4, "RichTextEditorWindow.EditWithoutFormatting")
        XCTAssertTrue(calls.confirmOptions[0].5)
        XCTAssertEqual(calls.commits.count, 1)
        XCTAssertTrue(runtime.handle("confirmPremiumSend", [.bool(true)]))
        XCTAssertEqual(calls.commits.last?.0, 7)
        XCTAssertEqual(calls.commits.last?.1, "stripFormatting")
        _ = runtime.handle("confirmPremiumSend", [.bool(true)])
        _ = runtime.flush()
        XCTAssertEqual(calls.commits.count, 2)

        calls.sendReply = (8, "needsPremium")
        try tap("send", in: runtime)
        XCTAssertTrue(runtime.handle("confirmPremiumSend", [.bool(false)]))
        XCTAssertEqual(calls.openedPremium, 2)
        XCTAssertEqual(calls.commits.count, 2)

        calls.sendMenuReply = (11, "direct")
        try openMenu("send", in: runtime)
        XCTAssertEqual(calls.sendMenuCalls.count, 1)
        XCTAssertEqual(calls.commits.last?.0, 11)
        XCTAssertEqual(calls.commits.last?.1, "direct")
    }

    func testFormulaScreenPreviewAndApply() throws {
        var results: [Value] = []
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("richTextEditor.formulaPreview") { args in
            let text = args[0].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text == "bad" {
                return .record(["image": .string(""), "width": .double(0), "height": .double(0), "status": .string("invalid")])
            }
            return .record([
                "image": .string(text.isEmpty ? "richTextFormula:empty" : "richTextFormula:expr:\(text)"),
                "width": .double(120),
                "height": .double(28),
                "status": .string("ok"),
            ])
        }
        libraries.implementAction("ui.done") { args, _ in results.append(args.first ?? .null) }
        let doc = try compile("chat.rich_editor.formula", libraries: libraries)
        XCTAssertEqual(doc.meta["analytics"], .string("chat.rich_editor.formula"))
        XCTAssertEqual(doc.meta["button"], .string("RichTextEditor.Apply"))
        let runtime = LoomRuntime(document: doc, initialState: ["latex": .string("  E=mc^2 \n")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertNotNil(element("preview", in: runtime))
        try input("latex", text: "bad", in: runtime)
        XCTAssertEqual(element("preview", in: runtime)?.style.accessibilityValue, "RichTextEditor.InvalidFormula")
        try input("latex", text: "  \\pi r^2  ", in: runtime)
        XCTAssertEqual(element("preview", in: runtime)?.style.accessibilityValue, "\\pi r^2")
        try submit("latex", in: runtime)
        XCTAssertEqual(results, [.string("\\pi r^2")])

        try input("latex", text: "   ", in: runtime)
        XCTAssertEqual(element("preview", in: runtime)?.style.accessibilityValue, "RichTextEditor.FormulaPreviewPlaceholder")
        primary(runtime)
        XCTAssertEqual(results, [.string("\\pi r^2"), .string("")])
    }

    func testCodeLanguageScreenSubmitsTypedLanguage() throws {
        var results: [Value] = []
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in results.append(args.first ?? .null) }
        let doc = try compile("chat.rich_editor.code_language", libraries: libraries)
        XCTAssertEqual(doc.meta["analytics"], .string("chat.rich_editor.code_language"))
        XCTAssertEqual(doc.meta["button"], .string("Modal.OK"))
        let runtime = LoomRuntime(document: doc, initialState: ["language": .string("python")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        try input("language", text: "swift", in: runtime)
        primary(runtime)
        XCTAssertEqual(results, [.string("swift")])

        try input("language", text: "", in: runtime)
        try submit("language", in: runtime)
        XCTAssertEqual(results, [.string("swift"), .string("")])
    }

    func testButtonEditorURLValidationCopyUserPickAndDelete() throws {
        var results: [Value] = []
        var shakes: [String] = []
        var menus: [(String, Value)] = []
        var pickRequests: [(String, Int)] = []
        var cancelledPicks = 0
        var profileUpdates: [String: (Value) -> Void] = [:]

        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("richTextEditor.buttonProfileName") { args, _, update in
            let id = args[0].text
            profileUpdates[id] = update
            if id == "42" { update(.string("Alice")) }
            return { profileUpdates[id] = nil }
        }
        libraries.implementAction("richTextEditor.pickButtonUser") { args, _ in
            pickRequests.append((args[0].text, args[1].asInt ?? -1))
        }
        libraries.implementAction("richTextEditor.cancelButtonUserPick") { _, _ in cancelledPicks += 1 }
        libraries.implement("richTextEditor.validateButtonURL") { args in
            let raw = args[0].text
            return raw.contains(".") ? .string("https://\(raw.lowercased())") : .null
        }
        libraries.implementAction("ui.menu") { args, _ in menus.append((args[0].text, args[1])) }
        libraries.implementAction("ui.shake") { args, _ in shakes.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in results.append(args.first ?? .null) }

        let doc = try compile("chat.rich_editor.inline_button", libraries: libraries)
        XCTAssertEqual(doc.meta["analytics"], .string("chat.rich_editor.inline_button"))
        XCTAssertEqual(doc.meta["button"], .string("Modal.Done"))

        let runtime = LoomRuntime(document: doc, initialState: [
            "label": .string("Open"),
            "actionKind": .string("url"),
            "actionText": .string("not-a-url"),
            "style": .string("none"),
            "isBlockPill": .bool(false),
            "showsDelete": .bool(true),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertNotNil(element("style.link", in: runtime))
        XCTAssertNotNil(element("delete", in: runtime))
        XCTAssertTrue(runtime.handle("actionPicked", [.string("url")]))
        _ = runtime.flush()
        XCTAssertEqual(cancelledPicks, 0)
        XCTAssertEqual(runtime.value(of: "actionText"), .string("not-a-url"))

        primary(runtime)
        XCTAssertEqual(shakes, ["url"])
        XCTAssertEqual(results, [])

        try input("url", text: "  EXAMPLE.COM ", in: runtime)
        try tap("style.primary", in: runtime)
        XCTAssertEqual(element("preview", in: runtime)?.style.image, "richTextButton.preview:url:primary:Open")
        primary(runtime)
        XCTAssertEqual(results.last, .record([
            "label": .string("Open"),
            "actionKind": .string("url"),
            "actionText": .string("https://example.com"),
            "profileId": .string(""),
            "style": .string("primary"),
        ]))

        try tap("action", in: runtime)
        XCTAssertEqual(menus.count, 1)
        XCTAssertEqual(menus[0].0, "actionPicked")
        XCTAssertTrue(runtime.handle("actionPicked", [.string("userProfile")]))
        XCTAssertEqual(cancelledPicks, 1)
        primary(runtime)
        XCTAssertEqual(shakes, ["url", "user"])

        try tap("user", in: runtime)
        XCTAssertEqual(pickRequests.count, 1)
        let version = pickRequests[0].1
        XCTAssertTrue(runtime.handle("actionPicked", [.string("copyText")]))
        XCTAssertEqual(cancelledPicks, 2)
        XCTAssertTrue(runtime.handle("userPicked", [.int(version), .string("99"), .string("Stale")]))
        XCTAssertEqual(runtime.value(of: "actionKind"), .string("copyText"))
        XCTAssertEqual(runtime.value(of: "actionText"), .string(""))
        XCTAssertEqual(runtime.value(of: "profileId"), .string(""))

        try input("url", text: "  promo  ", in: runtime)
        primary(runtime)
        XCTAssertEqual(results.last, .record([
            "label": .string("Open"),
            "actionKind": .string("copyText"),
            "actionText": .string("  promo  "),
            "profileId": .string(""),
            "style": .string("primary"),
        ]))

        XCTAssertTrue(runtime.handle("actionPicked", [.string("userProfile")]))
        try tap("user", in: runtime)
        let nextVersion = pickRequests[1].1
        XCTAssertTrue(runtime.handle("userPicked", [.int(nextVersion), .string("42"), .string("Alice")]))
        primary(runtime)
        XCTAssertEqual(results.last, .record([
            "label": .string("Open"),
            "actionKind": .string("userProfile"),
            "actionText": .string(""),
            "profileId": .string("42"),
            "style": .string("primary"),
        ]))

        try tap("delete", in: runtime)
        XCTAssertEqual(results.last, .null)

        let blockRuntime = LoomRuntime(document: doc, initialState: [
            "label": .string("Static"),
            "actionKind": .string("disabled"),
            "style": .string("none"),
            "isBlockPill": .bool(true),
            "showsDelete": .bool(false),
        ], libraries: libraries, trust: .app)
        blockRuntime.activateSources()
        _ = blockRuntime.flush()
        XCTAssertNil(element("style.link", in: blockRuntime))
        XCTAssertNil(element("delete", in: blockRuntime))
        primary(blockRuntime)
        XCTAssertEqual(results.last, .record([
            "label": .string("Static"),
            "actionKind": .string("disabled"),
            "actionText": .string(""),
            "profileId": .string(""),
            "style": .string("none"),
        ]))

        try input("label", text: "Edited", in: blockRuntime)
        try submit("label", in: blockRuntime)
        XCTAssertEqual(results.last, .record([
            "label": .string("Edited"),
            "actionKind": .string("disabled"),
            "actionText": .string(""),
            "profileId": .string(""),
            "style": .string("none"),
        ]))
    }
}
