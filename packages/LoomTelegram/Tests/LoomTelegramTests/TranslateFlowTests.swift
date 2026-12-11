import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class TranslateFlowTests: XCTestCase {
    private final class Harness {
        var calls: [String] = []
        var menus: [(event: String, items: [LoomMenuItem])] = []
        var confirmOptions: [[Value]] = []
        var confirms: [[Value]] = []
        var toasts: [String] = []
        var infos: [String] = []
        var links: [String] = []
        var doneCount = 0
        var pushState: ((Value) -> Void)?
        var runtime: LoomRuntime!

        func record(
            isInputMode: Bool = false,
            dismissOnly: Bool = true,
            hasSend: Bool = false,
            hasTranslateEntireChat: Bool = true,
            isRich: Bool = false,
            mode: String = "translate",
            copyRestrictionKind: String = "",
            canCopy: Bool = true,
            fromCode: String = "es",
            fromLanguageKey: String = "Translate.Language.Spanish",
            fromRevealed: Bool = true,
            fromCanReveal: Bool = false,
            toCode: String = "en",
            toLanguageKey: String = "Translate.Language.English",
            toneId: String = "neutral",
            isDefaultTone: Bool = true,
            styles: [Value] = [],
            styleId: String = "",
            selectedAuthor: String = "",
            emojify: Bool = false,
            limitExceeded: Bool = false,
            isTranslating: Bool = false,
            hasTranslated: Bool = true,
            translatedRichKey: String = "",
            fromRichKey: String = "",
            hasAlwaysUse: Bool = false,
            alwaysUse: Bool = false,
            canToggleAlwaysUse: Bool = true
        ) -> Value {
            .record([
                "ready": .bool(true),
                "isInputMode": .bool(isInputMode),
                "dismissOnly": .bool(dismissOnly),
                "hasSend": .bool(hasSend),
                "hasTranslateEntireChat": .bool(hasTranslateEntireChat),
                "isRich": .bool(isRich),
                "mode": .string(mode),
                "copyRestrictionKind": .string(copyRestrictionKind),
                "canCopy": .bool(canCopy),
                "fromCode": .string(fromCode),
                "fromLanguageKey": .string(fromLanguageKey),
                "fromSpans": .list([.record(["text": .string("Hola")])]),
                "fromRichKey": .string(fromRichKey),
                "fromRevealed": .bool(fromRevealed),
                "fromCanReveal": .bool(fromCanReveal),
                "toCode": .string(toCode),
                "toLanguageKey": .string(toLanguageKey),
                "toneId": .string(toneId),
                "isDefaultTone": .bool(isDefaultTone),
                "tones": .list([
                    .record(["id": .string("formal"), "title": .string("Formal")]),
                    .record(["id": .string("casual"), "title": .string("Casual")]),
                ]),
                "styles": .list(styles),
                "styleId": .string(styleId),
                "selectedAuthor": .string(selectedAuthor),
                "customPrompt": .string(""),
                "emojify": .bool(emojify),
                "limitExceeded": .bool(limitExceeded),
                "isTranslating": .bool(isTranslating),
                "hasTranslated": .bool(hasTranslated),
                "translatedSpans": .list([.record(["text": .string("Hello")])]),
                "translatedRichKey": .string(translatedRichKey),
                "loadingSpans": .list([.record(["text": .string("Hola")])]),
                "hasAlwaysUse": .bool(hasAlwaysUse),
                "alwaysUse": .bool(alwaysUse),
                "canToggleAlwaysUse": .bool(canToggleAlwaysUse),
            ])
        }

        func element(_ id: String) -> Element? {
            _ = runtime.flush()
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let el = try XCTUnwrap(element(id), "missing element \(id)", file: file, line: line)
            let action = try XCTUnwrap(el.style.onTap, "element \(id) has no onTap", file: file, line: line)
            runtime.perform(action: action, on: el)
            _ = runtime.flush()
        }

        func rightClick(_ id: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let el = try XCTUnwrap(element(id), "missing element \(id)", file: file, line: line)
            let action = try XCTUnwrap(el.style.onMenu, "element \(id) has no onMenu", file: file, line: line)
            runtime.perform(action: action, on: el)
            _ = runtime.flush()
        }
    }

    private func makeHarness(environment: LoomEnvironment? = nil, initial: ((Harness) -> Value)? = nil) throws -> Harness {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("TranslateUI/Sources/TranslateUI/Loom/translate.modal.loom"), encoding: .utf8)
        let h = Harness()
        let libraries = LoomTelegramLibraries.registry()

        libraries.implementSource("translate.state") { _, _, update in
            h.pushState = update
            if let value = initial?(h) {
                update(value)
            }
            return {}
        }
        libraries.implement("translate.languageMenu") { args in
            let sel = args.first?.asString ?? ""
            return .list([
                .record(["title": .string("🇬🇧 English"), "id": .string("en"), "checked": .bool(sel == "en")]),
                .record(["title": .string("🇪🇸 Spanish"), "id": .string("es"), "checked": .bool(sel == "es")]),
                .record(["title": .string("🇫🇷 French"), "id": .string("fr"), "checked": .bool(sel == "fr")]),
            ])
        }
        for name in ["setMode", "setFrom", "setTo", "setTone", "setStyle", "toggleEmojify", "setCustomPrompt", "revealFrom", "copyTranslation", "translateEntireChat", "toggleAlwaysUse", "apply", "openAboutCocoon", "openPremium", "createStyle", "editStyle", "shareStyle", "deleteStyle", "showStyleTooltip", "showLimitNotice"] {
            libraries.implementAction("translate.\(name)") { args, _ in
                let suffix = args.isEmpty ? "" : ":" + args.map { $0.text }.joined(separator: ",")
                h.calls.append("\(name)\(suffix)")
            }
        }
        libraries.implementAction("ui.menu") { args, _ in
            h.menus.append((args[0].text, LoomMenuItem.parse(args[1])))
        }
        libraries.implementAction("ui.confirmOption") { args, _ in h.confirmOptions.append(args) }
        libraries.implementAction("ui.confirm") { args, _ in h.confirms.append(args) }
        libraries.implementAction("ui.toast") { args, _ in h.toasts.append(args[0].text) }
        libraries.implementAction("ui.info") { args, _ in h.infos.append(args[0].text) }
        libraries.implementAction("ui.done") { _, _ in h.doneCount += 1 }
        libraries.implementAction("navigate.link") { args, _ in h.links.append(args[0].text) }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["rightButton"], .string("rightBar"))
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        h.runtime = runtime
        runtime.activateSources()
        _ = runtime.flush()
        return h
    }

    private func assertLanguageHeader(_ id: String, in h: Harness, shows expected: String, file: StaticString = #filePath, line: UInt = #line) throws {
        func elements(_ root: Element) -> [Element] { [root] + root.children.flatMap(elements) }

        let header = try XCTUnwrap(h.element(id), file: file, line: line)
        let children = elements(header)
        let label = try XCTUnwrap(children.first { $0.kind == .text }, file: file, line: line)
        XCTAssertEqual(LoomSpans.plainText(label.style.spans), expected, file: file, line: line)
        XCTAssertEqual(header.style.accessibilityLabel, expected, file: file, line: line)
        XCTAssertTrue(children.contains { $0.style.image == "icon.translateChevron" }, file: file, line: line)
    }

    func testRussianLanguagePackFormatsBothAIEditorHeaders() throws {
        let environment = DefaultEnvironment(strings: [
            "Translate.From": "ОРИГИНАЛ: %@",
            "Translate.To": "ПЕРЕВОД: %@",
            "Translate.Language.Russian": "Русский",
            "Translate.Language.English": "Английский",
        ])
        let h = try makeHarness(environment: environment) {
            $0.record(isInputMode: true, dismissOnly: false, hasSend: true, hasTranslateEntireChat: false, fromCode: "ru", fromLanguageKey: "Translate.Language.Russian")
        }

        try assertLanguageHeader("from_header", in: h, shows: "ОРИГИНАЛ: Русский")
        try assertLanguageHeader("to_header", in: h, shows: "ПЕРЕВОД: Английский")
    }

    func testLanguageHeadersHonorPositionalFormatsAndPlainLabels() throws {
        let environment = DefaultEnvironment(strings: [
            "Translate.From": "%1$@ (original)",
            "Translate.To": "To:",
            "Translate.Language.Spanish": "Spanish",
            "Translate.Language.English": "English",
        ])
        let h = try makeHarness(environment: environment) {
            $0.record(toneId: "formal", isDefaultTone: false)
        }

        try assertLanguageHeader("from_header", in: h, shows: "Spanish (original)")
        try assertLanguageHeader("to_header", in: h, shows: "To: English (Formal)")
    }

    func testMessageTranslateMenusRevealCopyAndTranslateEntireChat() throws {
        let h = try makeHarness { $0.record(isInputMode: false, dismissOnly: true, hasTranslateEntireChat: true, canCopy: true, fromRevealed: false, fromCanReveal: true) }

        XCTAssertNil(h.element("tab_selector"))
        XCTAssertNotNil(h.element("from_header"))
        XCTAssertNotNil(h.element("to_header"))
        XCTAssertNotNil(h.element("reveal_from"))
        XCTAssertNotNil(h.element("copy_button"))
        XCTAssertNotNil(h.element("copy_translation"))
        XCTAssertNotNil(h.element("translate_chat"))
        XCTAssertEqual(h.runtime.value(of: "titleKey"), .string("Translate.Title"))
        XCTAssertEqual(h.runtime.value(of: "button"), .record(["title": .string("Modal.OK"), "enabled": .bool(true), "image": .string(""), "imageInset": .int(0)]))

        try h.tap("from_header")
        XCTAssertEqual(h.menus.last?.event, "pickFrom")
        XCTAssertEqual(h.menus.last?.items.count, 3)
        XCTAssertTrue(h.runtime.handle("pickFrom", [.string("fr")]))
        XCTAssertEqual(h.calls.last, "setFrom:fr")

        try h.tap("to_header")
        XCTAssertEqual(h.menus.last?.event, "pickTo")
        let toneSubmenu = try XCTUnwrap(h.menus.last?.items.first)
        XCTAssertEqual(toneSubmenu.icon, "menu_tune_fork")
        XCTAssertEqual(toneSubmenu.submenu.map(\.reply), [.string("tone:neutral"), .string("tone:formal"), .string("tone:casual")])
        XCTAssertTrue(h.runtime.handle("pickTo", [.string("tone:formal")]))
        XCTAssertTrue(h.runtime.handle("pickTo", [.string("lang:fr")]))

        try h.tap("reveal_from")
        try h.tap("copy_button")
        try h.tap("copy_translation")
        try h.tap("translate_chat")
        XCTAssertEqual(h.calls, ["setFrom:fr", "setTone:formal", "setTo:fr", "revealFrom", "copyTranslation", "copyTranslation", "translateEntireChat"])
        XCTAssertEqual(h.toasts, ["Share.Link.Copied", "Share.Link.Copied"])
        XCTAssertEqual(h.doneCount, 1)

        XCTAssertTrue(h.runtime.handle("primary"))
        XCTAssertEqual(h.doneCount, 2)
    }

    func testCopyOnlyPrimaryButtonAndCopyRestriction() throws {
        let h = try makeHarness { $0.record(isInputMode: false, dismissOnly: false, hasTranslateEntireChat: false, canCopy: true) }
        XCTAssertEqual(h.runtime.value(of: "button"), .record(["title": .string("Context.Copy"), "enabled": .bool(true), "image": .string(""), "imageInset": .int(0)]))
        XCTAssertTrue(h.runtime.handle("primary"))
        XCTAssertEqual(h.calls, ["copyTranslation"])
        XCTAssertEqual(h.toasts, ["Share.Link.Copied"])
        XCTAssertEqual(h.doneCount, 0)

        h.pushState?(h.record(isInputMode: false, dismissOnly: true, hasTranslateEntireChat: true, copyRestrictionKind: "chat", canCopy: false))
        _ = h.runtime.flush()
        XCTAssertNil(h.element("copy_button"))
        XCTAssertNil(h.element("copy_translation"))
        XCTAssertNotNil(h.element("translate_chat"))
    }

    func testAIEditorTabsStylesContextMenusPromptAlwaysUseAndApplySend() throws {
        let styles: [Value] = [
            .record(["id": .string("prompt"), "title": .string("Prompt"), "fileId": .string(""), "isCustom": .bool(false), "isAuthor": .bool(false), "slug": .string(""), "authorUsername": .string("")]),
            .record(["id": .string("formal"), "title": .string("Formal"), "fileId": .string("100"), "isCustom": .bool(false), "isAuthor": .bool(false), "slug": .string(""), "authorUsername": .string("")]),
            .record(["id": .string("custom_1"), "title": .string("Pirate"), "fileId": .string("200"), "isCustom": .bool(true), "isAuthor": .bool(true), "slug": .string("pirate"), "authorUsername": .string("captain")]),
            .record(["id": .string("custom_2"), "title": .string("Chef"), "fileId": .string("300"), "isCustom": .bool(true), "isAuthor": .bool(false), "slug": .string("chef"), "authorUsername": .string("gordon")]),
        ]
        let h = try makeHarness {
            $0.record(isInputMode: true, dismissOnly: false, hasSend: true, hasTranslateEntireChat: false, isRich: true, mode: "style", styles: styles, styleId: "", emojify: false, hasAlwaysUse: true, alwaysUse: false)
        }

        XCTAssertEqual(h.runtime.value(of: "titleKey"), .string("Translate.AIEditor"))
        XCTAssertEqual(h.runtime.value(of: "rightBar"), .record(["image": .string("icon.chatActionInfo"), "label": .string("VoiceOver.Common.Info"), "hidden": .bool(false)]))
        XCTAssertNotNil(h.element("tab_selector"))
        XCTAssertNotNil(h.element("style_selector"))
        XCTAssertNotNil(h.element("emojify_toggle"))
        XCTAssertNotNil(h.element("always_use_ai"))
        XCTAssertNil(h.element("original"))

        XCTAssertTrue(h.runtime.handle("rightButton"))
        try h.tap("tab_style")
        XCTAssertEqual(h.calls, ["openAboutCocoon", "setMode:style", "showStyleTooltip:style.formal,Translate.SelectStyle"])

        try h.tap("style.custom_1")
        try h.tap("style_create")
        try h.tap("emojify_toggle")
        try h.tap("always_use_ai")
        XCTAssertTrue(h.runtime.handle("alwaysUseFailed"))
        XCTAssertEqual(h.infos, ["UnknownError"])

        try h.rightClick("style.custom_1")
        XCTAssertEqual(h.menus.last?.event, "styleMenu")
        XCTAssertEqual(h.menus.last?.items.map(\.reply), [.string("edit:custom_1"), .string("share:custom_1"), .int(2), .string("delete:custom_1")])
        XCTAssertTrue(h.runtime.handle("styleMenu", [.string("edit:custom_1")]))
        XCTAssertTrue(h.runtime.handle("styleMenu", [.string("share:custom_1")]))
        XCTAssertTrue(h.runtime.handle("styleMenu", [.string("delete:custom_1")]))
        XCTAssertEqual(h.confirmOptions.count, 1)
        XCTAssertTrue(h.runtime.handle("deleteStyleConfirmed", [.bool(true)]))

        try h.rightClick("style.custom_2")
        XCTAssertEqual(h.menus.last?.items.map(\.reply), [.string("share:custom_2"), .int(1), .string("delete:custom_2")])
        XCTAssertTrue(h.runtime.handle("styleMenu", [.string("delete:custom_2")]))
        XCTAssertEqual(h.confirms.count, 1)
        XCTAssertTrue(h.runtime.handle("deleteStyleNonAuthorConfirmed"))

        h.pushState?(h.record(isInputMode: true, dismissOnly: false, hasSend: true, hasTranslateEntireChat: false, isRich: true, mode: "style", styles: styles, styleId: "prompt", selectedAuthor: "captain"))
        _ = h.runtime.flush()
        let promptField = try XCTUnwrap(h.element("custom_prompt"))
        h.runtime.writeBinding(promptField, .string("Make it poetic"))
        _ = h.runtime.flush()
        XCTAssertTrue(h.runtime.handle("link", [.string("https://t.me/captain")]))
        XCTAssertEqual(h.links, ["https://t.me/captain"])

        XCTAssertTrue(h.runtime.handle("primary"))
        XCTAssertTrue(h.runtime.handle("extraAction"))
        XCTAssertEqual(h.doneCount, 2)
        XCTAssertTrue(h.calls.contains("setCustomPrompt:Make it poetic"))
        XCTAssertTrue(h.calls.contains("deleteStyle:custom_1,true"))
        XCTAssertTrue(h.calls.contains("deleteStyle:custom_2,false"))
        XCTAssertTrue(h.calls.contains("apply:false"))
        XCTAssertTrue(h.calls.contains("apply:true"))
    }

    func testLimitExceededShowsNoticeOnceAndOpensPremium() throws {
        let h = try makeHarness {
            $0.record(isInputMode: true, dismissOnly: false, hasSend: true, mode: "style", limitExceeded: true, isTranslating: false, hasTranslated: true)
        }
        XCTAssertEqual(h.runtime.value(of: "button"), .record(["title": .string("Premium.Limit.Increase"), "enabled": .bool(true), "image": .string("icon.translateX50Badge"), "imageInset": .int(6)]))
        XCTAssertNil(h.element("emojify_toggle"))
        XCTAssertEqual(h.calls, ["showLimitNotice"])

        h.pushState?(h.record(isInputMode: true, dismissOnly: false, hasSend: true, mode: "style", limitExceeded: true, isTranslating: false, hasTranslated: true))
        _ = h.runtime.flush()
        XCTAssertEqual(h.calls, ["showLimitNotice"])

        XCTAssertTrue(h.runtime.handle("primary"))
        XCTAssertEqual(h.doneCount, 1)
        XCTAssertEqual(h.calls, ["showLimitNotice", "openPremium"])
    }

    func testLoadingDisablesPrimaryAndRichMediaRenders() throws {
        let h = try makeHarness {
            $0.record(isInputMode: false, dismissOnly: true, isRich: true, isTranslating: true, hasTranslated: false, fromRichKey: "original")
        }
        XCTAssertEqual(h.runtime.value(of: "button"), .record(["title": .string("Modal.OK"), "enabled": .bool(false), "image": .string(""), "imageInset": .int(0)]))
        XCTAssertEqual(h.element("original_rich")?.style.image, "translate.rich:original")
        XCTAssertNotNil(h.element("translated_loading"))
        XCTAssertTrue(h.runtime.handle("primary"))
        XCTAssertEqual(h.doneCount, 0)

        h.pushState?(h.record(isInputMode: false, dismissOnly: true, isRich: true, isTranslating: false, hasTranslated: true, translatedRichKey: "translated_1", fromRichKey: "original"))
        _ = h.runtime.flush()
        XCTAssertEqual(h.element("translated_rich")?.style.image, "translate.rich:translated_1")
    }
}
