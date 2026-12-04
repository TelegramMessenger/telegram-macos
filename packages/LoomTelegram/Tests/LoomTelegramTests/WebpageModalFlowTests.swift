import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

// Legacy behaviour (S-322 and S-322.fix), asserted below unless marked manual:
// - main and secondary bottom buttons send main_button_pressed / secondary_button_pressed; loading and shine; secondary position top/bottom/left/right
// - standalone header: verification and status badges; close (with Webpage.Confirm.Close when closing behaviour is set) or back_button_pressed
// - the menu: fullscreen or exit fullscreen, reload, settings, invite to bot, install or remove from the attach menu (destructive, after a separator), close only for a standalone page with a back button; nothing for the age-verification bot
// - Esc (standalone and inside the browser, legacy escapeKeyAction + close()): back_button_pressed when the back button is shown, otherwise an unforced close that asks the browser (BrowserLinkManager.close(confirm: needCloseConfirmation)) or the standalone confirmation; always handled
// - window fullscreen toggles send fullscreen_changed {is_fullscreen: ...} to the page, also inside the browser where the browser keeps its own onToggleFullScreen and forwards the value to the selected tab's page; Swift plumbing, manual check, see claims/S-322.fix.md
// - the web view is the window's first responder when the page appears (legacy firstResponder()); manual check, see claims/S-322.fix.md

final class WebpageModalFlowTests: XCTestCase {
    private func source() throws -> String {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        return try String(contentsOf: packages.appendingPathComponent("WebAppUI/Sources/WebAppUI/Loom/webapp.webpage.loom"), encoding: .utf8)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func makeState(
        standalone: Bool = false,
        title: String = "Mini App",
        subtitle: String = "",
        isBackButton: Bool = false,
        hasVerification: Bool = false,
        hasStatus: Bool = false,
        inProgress: Bool = false,
        placeholderKind: String = "none",
        estimatedProgress: Double = 0,
        main: Value = .null,
        secondary: Value = .null,
        needCloseConfirmation: Bool = false,
        canShowMenuActions: Bool = true,
        isFullscreen: Bool = false,
        hasSettings: Bool = false,
        canInviteToBot: Bool = false,
        attachMenuState: String = "none"
    ) -> Value {
        .record([
            "standalone": .bool(standalone),
            "title": .string(title),
            "subtitle": .string(subtitle),
            "backgroundColor": .string("card"),
            "headerBackground": .string("card"),
            "headerTextColor": .string("#000000"),
            "headerSubtitleColor": .string("#999999"),
            "headerLight": .bool(true),
            "isBackButton": .bool(isBackButton),
            "backButtonWidth": .double(50),
            "backButtonHeight": .double(21),
            "backButtonAnchor": .record(["x": .double(0.5), "y": .double(10.0 / 21.0)]),
            "backLabelWidth": .double(36),
            "backLabelHeight": .double(21),
            "backTitleSpans": .list([.record(["text": .string("Back"), "host": .string("back"), "gen": .int(1)])]),
            "hasVerification": .bool(hasVerification),
            "verificationMedia": .string(hasVerification ? "peerStatus:1:left" : ""),
            "verificationWidth": .double(hasVerification ? 16 : 0),
            "verificationHeight": .double(hasVerification ? 16 : 0),
            "hasStatus": .bool(hasStatus),
            "statusMedia": .string(hasStatus ? "peerStatus:1" : ""),
            "statusWidth": .double(hasStatus ? 16 : 0),
            "statusHeight": .double(hasStatus ? 16 : 0),
            "inProgress": .bool(inProgress),
            "placeholderKind": .string(placeholderKind),
            "preloadSticker": .string(""),
            "estimatedProgress": .double(estimatedProgress),
            "bottomBarColor": .string("track"),
            "bottomBarBorderColor": .string("separator"),
            "main": main,
            "secondary": secondary,
            "needCloseConfirmation": .bool(needCloseConfirmation),
            "canShowMenuActions": .bool(canShowMenuActions),
            "isFullscreen": .bool(isFullscreen),
            "hasSettings": .bool(hasSettings),
            "canInviteToBot": .bool(canInviteToBot),
            "attachMenuState": .string(attachMenuState),
            "closeIcon": .string("webpage:close:dark"),
            "closeIconWidth": .double(14),
            "closeIconHeight": .double(14),
            "backIcon": .string("webpage:back:dark"),
            "backIconWidth": .double(10),
            "backIconHeight": .double(16),
            "moreIcon": .string("webpage:more:dark"),
            "moreIconWidth": .double(20),
            "moreIconHeight": .double(20),
        ])
    }

    private func button(_ text: String, isLoading: Bool = false, isShining: Bool = false, position: String? = nil) -> Value {
        var fields: [String: Value] = [
            "text": .string(text),
            "backgroundColor": .string("#2481cc"),
            "pressColor": .string("#1d68a6"),
            "textColor": .string("#ffffff"),
            "isLoading": .bool(isLoading),
            "isShining": .bool(isShining),
        ]
        if let position {
            fields["position"] = .string(position)
        }
        return .record(fields)
    }

    func testLoadingButtonsHeaderConfirmationAndMenuFlows() throws {
        let libraries = LoomTelegramLibraries.registry()
        var sourceCount = 0
        var pushState: ((Value) -> Void)?
        var calls: [String] = []
        var lastConfirm: (event: String, title: Value, message: String, confirm: String)?
        var lastMenu: (event: String, items: [Value])?

        libraries.implementSource("webpage.state") { _, _, update in
            sourceCount += 1
            pushState = update
            update(self.makeState(standalone: false, inProgress: true, placeholderKind: "spinner", estimatedProgress: 0.45))
            return {
                sourceCount -= 1
                pushState = nil
            }
        }
        libraries.implementAction("webpage.pressMain") { _, _ in calls.append("pressMain") }
        libraries.implementAction("webpage.pressSecondary") { _, _ in calls.append("pressSecondary") }
        libraries.implementAction("webpage.back") { _, _ in calls.append("back") }
        libraries.implementAction("webpage.close") { args, _ in calls.append("close(\(args.first?.isTruthy == true))") }
        libraries.implementAction("webpage.toggleFullscreen") { _, _ in calls.append("toggleFullscreen") }
        libraries.implementAction("webpage.reload") { _, _ in calls.append("reload") }
        libraries.implementAction("webpage.openSettings") { _, _ in calls.append("openSettings") }
        libraries.implementAction("webpage.inviteToBot") { _, _ in calls.append("inviteToBot") }
        libraries.implementAction("webpage.installBot") { _, _ in calls.append("installBot") }
        libraries.implementAction("webpage.removeBot") { _, _ in calls.append("removeBot") }
        libraries.implementAction("ui.confirm") { args, _ in
            lastConfirm = (args[0].text, args[1], args[2].text, args[3].text)
            calls.append("confirm(\(args[0].text))")
        }
        libraries.implementAction("ui.menu") { args, _ in
            let items: [Value]
            if case let .list(list) = args[1] {
                items = list
            } else {
                items = []
            }
            lastMenu = (args[0].text, items)
            calls.append("menu(\(args[0].text))")
        }

        let document = try Document(data: LoomCompiler.compile(source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("bot.mini_app"))
        XCTAssertEqual(document.meta["structuralAnimation"], .double(0.2))
        XCTAssertEqual(document.meta["background"], .string("clear"))

        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(sourceCount, 1)

        func push(_ state: Value) {
            pushState?(state)
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let target = try XCTUnwrap(element(id, in: runtime.root))
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
            _ = runtime.flush()
        }

        XCTAssertNil(element("header", in: runtime.root))
        XCTAssertEqual(element("webview", in: runtime.root)?.style.opacity, 0)
        XCTAssertNotNil(element("loading-spinner", in: runtime.root))
        XCTAssertEqual(element("loading-progress", in: runtime.root)?.style.opacity, 1)
        XCTAssertNil(element("buttons-block", in: runtime.root))

        push(makeState(standalone: false, inProgress: true, placeholderKind: "placeholder", estimatedProgress: 0.5))
        let placeholder = try XCTUnwrap(element("loading-placeholder", in: runtime.root))
        XCTAssertEqual(placeholder.style.keyframes?.values["opacity"], [1, 0.2])

        push(makeState(standalone: false, inProgress: true, placeholderKind: "sticker", estimatedProgress: 0.7))
        XCTAssertNotNil(element("loading-sticker", in: runtime.root))

        push(makeState(standalone: false, inProgress: false, placeholderKind: "none", estimatedProgress: 1.0))
        XCTAssertEqual(element("webview", in: runtime.root)?.style.opacity, 1)
        XCTAssertNil(element("loading-overlay", in: runtime.root))
        XCTAssertEqual(element("loading-progress", in: runtime.root)?.style.opacity, 0)

        push(makeState(main: button("Continue", isLoading: true, isShining: true)))
        XCTAssertNotNil(element("main-button", in: runtime.root))
        XCTAssertNotNil(element("main-button-loading", in: runtime.root))
        XCTAssertNil(element("secondary-button", in: runtime.root))
        try tap("main-button")
        XCTAssertEqual(calls, ["pressMain"])

        push(makeState(secondary: button("Cancel", position: "bottom")))
        XCTAssertNil(element("main-button", in: runtime.root))
        XCTAssertNotNil(element("secondary-button", in: runtime.root))
        try tap("secondary-button")
        XCTAssertEqual(calls, ["pressMain", "pressSecondary"])

        push(makeState(main: button("Main"), secondary: button("Secondary", position: "top")))
        let topBlock = try XCTUnwrap(element("buttons-block", in: runtime.root))
        XCTAssertEqual(topBlock.style.height, 130)
        XCTAssertEqual(topBlock.children.map(\.style.id), ["secondary-button", "main-button"])

        push(makeState(main: button("Main"), secondary: button("Secondary", position: "bottom")))
        let bottomBlock = try XCTUnwrap(element("buttons-block", in: runtime.root))
        XCTAssertEqual(bottomBlock.style.height, 130)
        XCTAssertEqual(bottomBlock.children.map(\.style.id), ["main-button", "secondary-button"])

        push(makeState(main: button("Main"), secondary: button("Secondary", position: "left")))
        let leftBlock = try XCTUnwrap(element("buttons-block", in: runtime.root))
        XCTAssertEqual(leftBlock.style.height, 70)
        XCTAssertEqual(leftBlock.children.map(\.style.id), ["secondary-button", "main-button"])

        push(makeState(main: button("Main"), secondary: button("Secondary", position: "right")))
        let rightBlock = try XCTUnwrap(element("buttons-block", in: runtime.root))
        XCTAssertEqual(rightBlock.style.height, 70)
        XCTAssertEqual(rightBlock.children.map(\.style.id), ["main-button", "secondary-button"])

        push(makeState(main: button("")))
        XCTAssertNil(element("buttons-block", in: runtime.root))

        calls.removeAll()
        push(makeState(standalone: true, title: "Demo Bot", isBackButton: false, hasVerification: true, hasStatus: true, needCloseConfirmation: false))
        XCTAssertNotNil(element("header", in: runtime.root))
        XCTAssertNotNil(element("header-verification", in: runtime.root))
        XCTAssertNotNil(element("header-status", in: runtime.root))
        XCTAssertNotNil(element("header-close", in: runtime.root))
        try tap("header-close")
        XCTAssertEqual(calls, ["close(true)"])

        calls.removeAll()
        push(makeState(standalone: true, title: "Demo Bot", isBackButton: false, needCloseConfirmation: true))
        try tap("header-close")
        XCTAssertEqual(calls, ["confirm(confirmClose)"])
        XCTAssertEqual(lastConfirm?.event, "confirmClose")
        XCTAssertTrue(runtime.handle("confirmClose"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["confirm(confirmClose)", "close(true)"])

        calls.removeAll()
        push(makeState(
            standalone: true,
            title: "Demo Bot",
            isBackButton: true,
            needCloseConfirmation: true,
            canShowMenuActions: true,
            isFullscreen: false,
            hasSettings: true,
            canInviteToBot: true,
            attachMenuState: "remove"
        ))
        let back = try XCTUnwrap(element("header-back", in: runtime.root))
        var caption: Element?
        back.forEachDescendant { if $0.kind == .text { caption = $0 } }
        let backCaption = try XCTUnwrap(caption)
        XCTAssertEqual(back.style.width, 50)
        XCTAssertEqual(back.style.height, 21)
        XCTAssertEqual(back.style.anchor, .record(["x": .double(0.5), "y": .double(10.0 / 21.0)]))
        XCTAssertEqual(backCaption.style.width, 36)
        XCTAssertEqual(backCaption.style.height, 21)
        XCTAssertEqual(backCaption.style.offsetY, -1)
        XCTAssertEqual(backCaption.style.spans, .list([.record(["text": .string("Back"), "host": .string("back"), "gen": .int(1)])]))
        try tap("header-back")
        XCTAssertEqual(calls, ["back"])

        calls.removeAll()
        try tap("header-more")
        XCTAssertEqual(calls, ["menu(menuPicked)"])
        let removeIds = (lastMenu?.items ?? []).map { item -> String in
            if case let .record(fields) = item {
                if fields["separator"]?.isTruthy == true { return "---" }
                return fields["id"]?.text ?? ""
            }
            return ""
        }
        XCTAssertEqual(removeIds, ["fullscreen", "reload", "settings", "invite", "---", "removeBot", "close"])

        calls.removeAll()
        for action in ["fullscreen", "reload", "settings", "invite", "removeBot", "installBot", "close"] {
            XCTAssertTrue(runtime.handle("menuPicked", [.string(action)]))
            _ = runtime.flush()
        }
        XCTAssertEqual(calls, ["toggleFullscreen", "reload", "openSettings", "inviteToBot", "removeBot", "installBot", "confirm(confirmClose)"])

        calls.removeAll()
        push(makeState(standalone: true, isBackButton: false, canShowMenuActions: true, isFullscreen: true, attachMenuState: "install"))
        try tap("header-more")
        let installIds = (lastMenu?.items ?? []).compactMap { item -> String? in
            guard case let .record(fields) = item else { return nil }
            return fields["id"]?.text
        }
        XCTAssertEqual(installIds, ["fullscreen", "reload", "installBot"])

        calls.removeAll()
        push(makeState(standalone: true, isBackButton: false, canShowMenuActions: false))
        try tap("header-more")
        XCTAssertEqual(calls, [])

        calls.removeAll()
        push(makeState(standalone: false, isBackButton: false, needCloseConfirmation: true))
        XCTAssertTrue(runtime.handle("escape", [.bool(true)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["back"])
        XCTAssertTrue(runtime.handle("escape", [.bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["back", "close(false)"])

        calls.removeAll()
        push(makeState(standalone: true, isBackButton: true, needCloseConfirmation: true))
        XCTAssertTrue(runtime.handle("escape", [.bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["close(false)"])
        XCTAssertTrue(runtime.handle("escape", [.bool(true)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["close(false)", "back"])

        runtime.stopSources()
        XCTAssertEqual(sourceCount, 0)
    }

    func testWebpageCapabilitiesRequireAppTrust() throws {
        let libraries = LoomTelegramLibraries.registry()
        XCTAssertThrowsError(try LoomCompiler.compile(source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
    }
}
