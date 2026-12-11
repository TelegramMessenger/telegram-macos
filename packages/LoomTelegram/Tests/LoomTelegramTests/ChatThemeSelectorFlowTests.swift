import CoreGraphics
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatThemeSelectorFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the panel appears once the themes and the current chat theme are loaded, with the opening theme selected: testOpeningWaitsForSessionAndCatalogAndSelectsInstalledTheme, testOpeningRecentersAnOffscreenThemeAndEscapeUsesTheCancelResult",
        "the list holds No Theme, the collectible gift themes and, once every gift page is loaded, the standard themes; legacy loaded the next gift page when the list scrolled to its end, Loom loads it from a trailing Show More tile because a horizontal ScrollView has no scroll-end event (notes/polish/S-481.md): testCollectibleLoadingAndPagingPreserveSelectionAndFinishWithStandardThemes",
        "selecting a theme previews it in the chat without saving: testSelectionPreviewsWithoutSavingAndBubblesRegenerateTheCatalog",
        "the Colorful switch previews the bubble mode and regenerates the thumbnails: testSelectionPreviewsWithoutSavingAndBubblesRegenerateTheCatalog",
        "Apply Theme shows only when the selection differs from the installed theme; it saves the theme, closes keeping the preview, clears the preview when the request finishes, and saves a changed bubble mode 0.5 s later: testStandardThemeAndExplicitNoThemeApplyWithDeferredPreviewCleanup",
        "a collectible theme already used in another chat asks to move it there first; cancelling does not apply: testCollectibleAlreadyInAnotherChatRequiresConfirmationAndCancelDoesNotApply, testUnassignedCollectibleAppliesWithoutConfirmation, testMissingOwnerAndStaleLookupNeverCommit",
        "Select Background opens the wallpaper chooser for this chat and closes the panel when a wallpaper is set: testWallpaperChooserUsesCompletionAndCanReopenAfterCancellation",
        "Reset to Default shows when the chat wallpaper differs from the selected theme's, removes the chat wallpaper and closes: testWallpaperComparisonTracksTheSelectedThemeAndLiveChatWallpaper",
        "the close button and Escape close the panel and drop the preview: testOpeningRecentersAnOffscreenThemeAndEscapeUsesTheCancelResult",
        "hovering a theme plays its animated emoji; closing cancels the sources: testHoverOnlyPlaysTheHoveredStickerAndSourcesCancelOnDismissal",
    ]

    func testOpeningWaitsForSessionAndCatalogAndSelectsInstalledTheme() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.document.meta["analytics"], "chat.theme")
        XCTAssertNil(flow.document.meta["presentation"])
        XCTAssertNil(flow.element("cancel"))
        flow.catalog()
        XCTAssertEqual(flow.state("ready"), false)
        flow.session(selected: "emoji:🌷", installed: "emoji:🌷", bubbled: false, wallpaper: 2)
        XCTAssertEqual(flow.state("ready"), true)
        XCTAssertEqual(flow.state("selection"), "emoji:🌷")
        XCTAssertEqual(flow.state("bubbled"), false)
        XCTAssertNil(flow.element("apply"))
        XCTAssertNil(flow.element("removeWallpaper"))
        XCTAssertNotNil(flow.element("none"))
        XCTAssertNotNil(flow.element("emoji:🌷"))
        XCTAssertTrue(flow.calls.contains(.init("catalog", [false])))
        let panelGlass = try XCTUnwrap(flow.find { $0.kind == .rect && $0.style.backdrop != .null })
        guard case let .record(glass) = panelGlass.style.backdrop else { return XCTFail("Expected the wallpaper panel glass") }
        XCTAssertEqual(glass["forceBlur"], .bool(true))
    }

    func testOpeningRecentersAnOffscreenThemeAndEscapeUsesTheCancelResult() throws {
        let flow = try Flow()
        flow.session(selected: "emoji:🌷", installed: "emoji:🌷")
        flow.catalog()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        layout.layout(flow.runtime.root, in: CGSize(width: 180, height: 230))
        let strip = try XCTUnwrap(flow.find { $0.kind == .hscroll })
        XCTAssertEqual(strip.frame.height, 90)
        XCTAssertEqual(flow.element("emoji:🌷")?.frame.width, 80)
        XCTAssertGreaterThan(strip.scrollOffset.x, 0)
        flow.reply("cancel")
        XCTAssertEqual(flow.actions, [.init("ui.done", [true])])
    }

    func testSelectionPreviewsWithoutSavingAndBubblesRegenerateTheCatalog() throws {
        let flow = try Flow()
        flow.session()
        flow.catalog()
        try flow.tap("emoji:🌷")
        XCTAssertEqual(flow.state("selection"), "emoji:🌷")
        XCTAssertNotNil(flow.element("apply"))
        try flow.tap("colorful")
        XCTAssertEqual(flow.state("bubbled"), false)
        flow.catalog()
        XCTAssertEqual(flow.state("selection"), "emoji:🌷")
        try flow.tap("none")
        XCTAssertEqual(flow.state("selection"), "none")
        XCTAssertNil(flow.element("apply"))
        XCTAssertEqual(flow.actions, [
            .init("preview", ["emoji:🌷", true]), .init("preview", ["emoji:🌷", false]), .init("preview", ["none", false]),
        ])
        try flow.tap("cancel")
        XCTAssertEqual(flow.actions.last, .init("ui.done", [true]))
    }

    func testWallpaperComparisonTracksTheSelectedThemeAndLiveChatWallpaper() throws {
        let flow = try Flow()
        flow.session(wallpaper: 2)
        flow.catalog()
        XCTAssertNotNil(flow.element("removeWallpaper"))
        try flow.tap("emoji:🌷")
        XCTAssertNil(flow.element("removeWallpaper"))
        flow.session(wallpaper: 3)
        XCTAssertEqual(flow.state("selection"), "emoji:🌷")
        XCTAssertNotNil(flow.element("removeWallpaper"))
        try flow.tap("removeWallpaper")
        XCTAssertEqual(Array(flow.actions.suffix(2)), [.init("removeWallpaper"), .init("ui.done", [true])])
    }

    func testWallpaperChooserUsesCompletionAndCanReopenAfterCancellation() throws {
        let flow = try Flow()
        flow.session()
        flow.catalog()
        try flow.tap("wallpaper")
        XCTAssertEqual(flow.actions, [.init("chooseWallpaper", ["wallpaperApplied"])])
        try flow.tap("wallpaper")
        XCTAssertEqual(flow.actions.count, 2)
        flow.reply("wallpaperApplied")
        XCTAssertEqual(flow.actions.last, .init("ui.done", [true]))
    }

    func testStandardThemeAndExplicitNoThemeApplyWithDeferredPreviewCleanup() throws {
        for selection in ["emoji:🌷", "none"] {
            let flow = try Flow()
            let installed = selection == "none" ? "emoji:🌷" : "none"
            flow.session(selected: .string(installed), installed: .string(installed))
            flow.catalog()
            try flow.tap(selection)
            try flow.tap("colorful")
            flow.catalog()
            try flow.tap("apply")
            XCTAssertEqual(flow.actions.last, .init("checkOwner", [.string(selection), "ownerChecked"]))
            flow.reply("ownerChecked", [.string(selection), "available", ""])
            XCTAssertEqual(Array(flow.actions.suffix(2)), [
                .init("apply", [.string(selection), false]), .init("ui.done", [false]),
            ])
            XCTAssertEqual(flow.state("saving"), true)
            flow.reply("ownerChecked", [.string(selection), "available", ""])
            XCTAssertEqual(flow.actions.filter { $0.name == "apply" }.count, 1)
        }
    }

    func testUnassignedCollectibleAppliesWithoutConfirmation() throws {
        let flow = try Flow()
        flow.session()
        flow.catalog()
        try flow.tap("gift:desk")
        try flow.tap("apply")
        flow.reply("ownerChecked", ["gift:desk", "available", ""])
        XCTAssertEqual(Array(flow.actions.suffix(2)), [.init("apply", ["gift:desk", true]), .init("ui.done", [false])])
    }

    func testCollectibleAlreadyInAnotherChatRequiresConfirmationAndCancelDoesNotApply() throws {
        let flow = try Flow()
        flow.session()
        flow.catalog()
        try flow.tap("gift:desk")
        try flow.tap("apply")
        flow.reply("ownerChecked", ["gift:desk", "transfer", "Morgan"])
        XCTAssertEqual(flow.actions.last, .init("ui.confirm", ["transferConfirmed", "ChatTheme.UniqueGift.Replace.Title", "ChatTheme.UniqueGift.Replace.Confirm Morgan", "Modal.Yes"]))
        XCTAssertEqual(flow.state("saving"), false)
        XCTAssertFalse(flow.actions.contains { $0.name == "apply" || $0.name == "ui.done" })
        try flow.tap("apply")
        flow.reply("ownerChecked", ["gift:desk", "transfer", "Morgan"])
        flow.reply("transferConfirmed")
        XCTAssertEqual(Array(flow.actions.suffix(2)), [.init("apply", ["gift:desk", true]), .init("ui.done", [false])])
    }

    func testMissingOwnerAndStaleLookupNeverCommit() throws {
        let flow = try Flow()
        flow.session()
        flow.catalog()
        try flow.tap("gift:desk")
        try flow.tap("apply")
        flow.reply("ownerChecked", ["gift:desk", "missing", ""])
        XCTAssertEqual(flow.state("pending"), "")
        XCTAssertEqual(flow.state("saving"), false)
        try flow.tap("apply")
        try flow.tap("emoji:🌷")
        flow.reply("ownerChecked", ["gift:desk", "transfer", "Morgan"])
        flow.reply("transferConfirmed")
        XCTAssertEqual(flow.state("selection"), "emoji:🌷")
        XCTAssertFalse(flow.actions.contains { ["ui.confirm", "apply", "ui.done"].contains($0.name) })
    }

    func testCollectibleLoadingAndPagingPreserveSelectionAndFinishWithStandardThemes() throws {
        let flow = try Flow()
        flow.session()
        flow.catalog(loading: true, canLoadMore: true, withStandardThemes: false)
        XCTAssertNotNil(flow.element("gift:desk"))
        XCTAssertNil(flow.element("emoji:🌷"))
        XCTAssertNil(flow.find { $0.style.image == "gift-thumb" })
        try flow.tap("gift:desk")
        XCTAssertEqual(flow.actions.last, .init("preview", ["gift:desk", true]))
        try flow.tap("loadMore")
        XCTAssertEqual(flow.actions.last, .init("loadMore"))
        flow.catalog()
        XCTAssertEqual(flow.state("selection"), "gift:desk")
        XCTAssertNotNil(flow.find { $0.style.image == "gift-thumb" })
        XCTAssertNotNil(flow.element("emoji:🌷"))
        XCTAssertNil(flow.element("loadMore"))
        flow.reply("scrollEnd")
        XCTAssertEqual(flow.actions.filter { $0.name == "loadMore" }.count, 1)
    }

    func testHoverOnlyPlaysTheHoveredStickerAndSourcesCancelOnDismissal() throws {
        let flow = try Flow()
        flow.session()
        flow.catalog()
        try flow.hover("gift:desk", true)
        XCTAssertEqual(flow.state("hovered"), "gift:desk")
        XCTAssertNotNil(flow.find { $0.style.image == "sticker:481:play" })
        try flow.hover("gift:desk", false)
        XCTAssertEqual(flow.state("hovered"), "")
        XCTAssertNotNil(flow.find { $0.style.image == "sticker:481:still" })
        try flow.tap("cancel")
        flow.runtime.stopSources()
        XCTAssertEqual(Set(flow.calls.filter { $0.name.hasPrefix("stop") }.map(\.name)), ["stop:session", "stop:catalog"])
    }

    func testAccessibilityLabelsMatchTheSwiftCatalog() throws {
        let flow = try Flow()
        flow.session()
        flow.catalog(loading: true)
        XCTAssertEqual(flow.element("none")?.style.accessibilityLabel, "No Theme")
        XCTAssertEqual(flow.element("gift:desk")?.style.accessibilityLabel, "Loading")
        flow.catalog()
        XCTAssertEqual(flow.element("gift:desk")?.style.accessibilityLabel, "Gift, هدية طويلة جدًا لصديق يقرأ من اليمين إلى اليسار #123456")
        XCTAssertEqual(flow.element("gift:9007199254740993")?.style.accessibilityLabel, "Gift")
        XCTAssertEqual(flow.element("emoji:🌷")?.style.accessibilityLabel, "🌷")
    }

    private struct Call: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Flow {
        let document: Document
        let runtime: LoomRuntime
        private var publishSession: ((Value) -> Void)?
        private var publishCatalog: ((Value) -> Void)?
        private(set) var calls: [Call] = []
        var actions: [Call] { calls.filter { !["session", "catalog"].contains($0.name) && !$0.name.hasPrefix("stop") } }

        init() throws {
            var packages = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { packages.deleteLastPathComponent() }
            let path = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.themeSelector.loom")
            let source = try String(contentsOf: path, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            let context = DefaultEnvironment(strings: [
                "Chat.ChatTheme.NoTheme": "No\nTheme",
                "ChatTheme.UniqueGift.Replace.Confirm": "ChatTheme.UniqueGift.Replace.Confirm %@",
                "VoiceOver.Common.Gift": "Gift",
                "VoiceOver.Common.Loading": "Loading",
            ])
            runtime = LoomRuntime(document: document, environment: context, libraries: libraries, trust: .app)
            libraries.implementSource("chatThemeSelector.session") { [weak self] _, _, publish in
                self?.publishSession = publish
                self?.calls.append(.init("session"))
                return { [weak self] in self?.calls.append(.init("stop:session")) }
            }
            libraries.implementSource("chatThemeSelector.catalog") { [weak self] args, _, publish in
                self?.publishCatalog = publish
                self?.calls.append(.init("catalog", args))
                return { [weak self] in self?.calls.append(.init("stop:catalog")) }
            }
            for name in ["preview", "checkOwner", "apply", "chooseWallpaper", "removeWallpaper", "loadMore"] {
                libraries.implementAction("chatThemeSelector." + name) { [weak self] args, _ in self?.calls.append(.init(name, args)) }
            }
            for name in ["ui.confirm", "ui.done"] {
                libraries.implementAction(name) { [weak self] args, _ in self?.calls.append(.init(name, args)) }
            }
            runtime.libraries = libraries
            runtime.activateSources()
            flush()
        }

        func session(selected: Value = "none", installed: Value = "none", bubbled: Value = true, wallpaper: Value = 1) {
            publishSession?(["peer": "Taylor", "selected": selected, "installed": installed, "bubbled": bubbled, "wallpaper": wallpaper, "defaultWallpaper": 1])
            flush()
        }

        func catalog(loading: Bool = false, canLoadMore: Bool = false, withStandardThemes: Bool = true) {
            var themes: [Value] = [
                ["id": "gift:desk", "image": .string(loading ? "" : "gift-thumb"), "sticker": "sticker:481", "avatar": "",
                 "giftTitle": "هدية طويلة جدًا لصديق يقرأ من اليمين إلى اليسار", "giftNumber": 123456],
                ["id": "gift:9007199254740993", "image": "generic-gift-thumb", "sticker": "", "avatar": ""],
            ]
            var wallpapers: [String: Value] = ["none": 1, "gift:desk": 3, "gift:9007199254740993": 1]
            if withStandardThemes {
                themes.append(["id": "emoji:🌷", "image": "emoji-thumb", "emoji": "🌷", "sticker": "", "avatar": ""])
                wallpapers["emoji:🌷"] = 2
            }
            publishCatalog?([
                "themes": .list(themes),
                "wallpapers": .record(wallpapers),
                "canLoadMore": .bool(canLoadMore),
                "appearanceBubbled": false,
                "wallpaperKind": "none",
            ])
            flush()
        }

        func state(_ slot: String) -> Value? { runtime.value(of: slot) }

        func find(_ predicate: (Element) -> Bool) -> Element? {
            guard let root = runtime.root else { return nil }
            var pending = [root]
            while let node = pending.popLast() {
                if predicate(node) { return node }
                pending.append(contentsOf: node.children)
            }
            return nil
        }

        func element(_ id: String) -> Element? { find { $0.style.id == id } }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
            flush()
        }

        func hover(_ id: String, _ hovering: Bool) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onHover, id), on: element, arguments: [.bool(hovering)])
            flush()
        }

        func reply(_ event: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, args))
            flush()
        }

        private func flush() {
            _ = runtime.flush()
        }
    }
}
