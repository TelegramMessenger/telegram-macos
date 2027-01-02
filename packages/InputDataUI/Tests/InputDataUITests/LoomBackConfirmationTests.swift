import XCTest
import UITestSupport
@testable import InputDataUI
import LoomUI
import LoomTelegram
import LoomCompiler
import TelegramTheme
import ColorPalette

final class LoomBackConfirmationTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private let source = LoomScreenSource.binary(Document().encoded())
    override class func setUp() { UITestBootstrap.install(); LoomCompilation.compile = { (try LoomCompiler.compile($0, prelude: $1, libraries: $2, trust: $3), [:]) } }
    private func screen(_ name: String, events: @escaping (String) -> Void) throws -> LoomScreenController {
        let screen = try compiledPage(name, String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).loom"), encoding: .utf8))
        screen.onEvent = { name, _ in events(name) }; return screen
    }
    private func setupChrome(height: Int) throws -> Document {
        let original = theme, saved = (LoomSkinHost.presentations, LoomSkinHost.motionDuration, LoomModals.skinned, LoomCompilation.compile, LoomSkinHost.split, LoomSkinHost.official, LoomSkinHost.tokens)
        addTeardownBlock {
            (LoomSkinHost.presentations, LoomSkinHost.motionDuration, LoomModals.skinned, LoomCompilation.compile, LoomSkinHost.split, LoomSkinHost.official, LoomSkinHost.tokens) = saved
            telegramUpdateTheme(original, animated: false)
        }
        LoomCompilation.compile = { (try LoomCompiler.compile($0, prelude: $1, libraries: $2, trust: $3), [:]) }
        LoomSkinHost.motionDuration = 0
        LoomSkinHost.presentations["*"] = ["kind": "modal"]
        let header = try String(contentsOf: LoomTestFixtures.packages.deletingLastPathComponent().appendingPathComponent("skins/tdesktop/components/ModalChromeHeader.loom"), encoding: .utf8)
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.styled(tokens: ["modalHeaderHeight": height])).appending(header)
        let document = try String(contentsOf: LoomTestFixtures.packages.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/modal.chrome.loom"), encoding: .utf8)
        return try LoomCompiler.compile(document, prelude: prelude, libraries: LoomTelegramLibraries.registry())
    }
    func testPanelReleasesBothWindowsOnceAndCancelsReadiness() throws {
        let failures = ["detached", "invalid", "place", "emptyWindow", "emptyStrip"]
        let routes = failures + ["early", "panelReady", "escape", "close", "parentPointer", "left", "right", "focusLost", "focus", "leftRelease", "rightRelease"]
        let original = Platform.current
        Platform.install(Platform.headless())
        defer { Platform.install(original) }
        let path = "EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.reactions.popup.loom"
        let text = try String(contentsOf: LoomTestFixtures.packages.appendingPathComponent(path), encoding: .utf8)
        let keys = "meta ready = \"loaded\"\nmeta readyWithoutTimeout = true\nimport ui\nstate loaded = false\nstate editing = true\non key(name) { if name == \"escape\" && editing { editing = false } else { ui.pass() } }\nZStack {}"
        let pending = try LoomCompiler.compile(keys, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry()).encoded()
        let parent = UITestBootstrap.window(120, 60), anchor = try XCTUnwrap(parent.contentHost)
        defer { parent.close() }
        for route in routes {
            parent.orderOut(nil)
            weak var retired: LoomScreenController?
            let popup = try autoreleasepool { () throws -> Window? in
                let page = try LoomScreenController(.binary(pending), environment: environment)
                page.libraries = LoomLibraries(LoomTelegramLibraries.declarations)
                page.libraries?.implementAction("ui.pass") { [weak page] _, _ in page?.passKey() }
                retired = page
                page.view.frame = CGRect(x: 0, y: 0, width: 320, height: 300)
                var body = text.replacingOccurrences(of: "on \(route)(", with: "on omitted(")
                if route == "emptyWindow" { body = body.replacingOccurrences(of: "rect(x, y, 360, 340)", with: "rect(x, y, 0, 340)") }
                if route == "emptyStrip" { body = body.replacingOccurrences(of: "anchorHeight - 20)", with: "0)") }
                let motion = route == "invalid" ? Data() : try LoomCompiler.compile(body, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry()).encoded()
                var removals = 0, closes = 0, ready = 0
                page.onClose = { closes += 1 }
                page.afterDisappear = { removals += 1 }
                page.onEvent = { name, _ in if name == "panelReady" { ready += 1 } }
                let count = anchor.subhosts.count
                let shown = LoomScreens.panel(page, from: route == "detached" ? page.view : anchor, parent: parent, named: "", document: .binary(motion))
                XCTAssertEqual(shown, !failures.contains(route), route)
                defer { XCTAssertEqual([removals, closes], [1, 1], route) }
                XCTAssertEqual(anchor.subhosts.count, count + (shown ? 1 : 0), route)
                guard shown else { return nil }
                let popup = try XCTUnwrap(page.view.window as? Window), close = try XCTUnwrap(page.popFromStack)
                popup._canBecomeKey = true
                popup.becomeKey()
                defer { close() }
                if route != "early" { page.readyOnce() }
                switch route {
                case "panelReady": break
                case "focusLost", "focus":
                    popup.resignKey()
                    popup.becomeKey()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                    XCTAssertNotNil(page.popFromStack)
                    popup.resignKey()
                    wait { page.popFromStack == nil }
                    XCTAssertFalse(parent.isKeyWindow)
                case "leftRelease", "rightRelease":
                    let point = page.view.convert(CGPoint(x: page.view.bounds.maxX - 2, y: 2), to: nil)
                    XCTAssertFalse(try XCTUnwrap(popup.host(at: point)).isWithin(page.view))
                    let event = try XCTUnwrap(popup.mouseEvent(route == "leftRelease" ? .mouseUp : .rightMouseUp, at: point).loomEvent)
                    XCTAssertTrue(popup.router.pointer(event, blocksSwipe: { false }))
                case "parentPointer", "left", "right":
                    let kinds: [PlatformEventKind] = route == "right" ? [.rightMouseDown, .rightMouseUp] : [.mouseDown, .mouseUp]
                    for kind in kinds {
                        let event = try XCTUnwrap(parent.mouseEvent(kind, at: .zero).loomEvent)
                        XCTAssertEqual(parent.router.pointer(event, blocksSwipe: { false }), kind == kinds.last)
                    }
                default:
                    let target: HandlerWindow = route == "close" ? popup : parent
                    let escape = try XCTUnwrap(UITestBootstrap.event(.keyDown, in: target, key: .Escape).loomEvent)
                    for first in route == "early" ? [false] : [true, false] {
                        XCTAssertEqual(target.router.key(escape, isKeyWindow: { true }), .invoked)
                        XCTAssertEqual(page.popFromStack != nil, first)
                    }
                }
                XCTAssertNil(page.popFromStack, route)
                page.readyOnce()
                XCTAssertEqual(ready, route == "early" || route == "panelReady" ? 0 : 1, route)
                XCTAssertEqual(anchor.subhosts.count, count)
                for target in [parent, popup] { XCTAssertFalse(target.router.hasKey(target === parent ? .max : KeyboardKey.Escape.rawValue, atLeast: .modal)) }
                return popup
            }
            withExtendedLifetime(popup) { XCTAssertNil(retired) }
        }
    }

    #if os(macOS)
    func testModalNavigationBackEscapeAndClose() throws {
        final class PointerWindow: Window {
            var pointer = CGPoint.zero
            override var isKeyWindow: Bool { true }
            override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
        }
        let window = PointerWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        let panel = PointerWindow(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.keyRoutingParent = window
        for host in [window, panel] { host.isReleasedWhenClosed = false }
        defer { panel.close(); window.close() }
        let original = theme, desktop = try setupChrome(height: 48)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        func themed() -> LoomTheme { var look = LoomTheme.light; look.colors["card"] = theme.colors.background.cgColor; return look }
        let environment = LoomUIEnvironment(themeKey: { ObjectIdentifier(theme) }, retheme: { $0.theme = themed() }) { LoomUIContext(theme: themed(), localize: { $0 }) }
        for (action, pushed, layer) in [("modal.left", true, true), ("escape", true, true), ("modal.right", true, true), ("escape", false, true),
                                        ("modal.left", true, false), ("escape", true, false), ("modal.right", true, false), ("modal.right", false, false), ("escape", false, false)] {
            let root = try LoomScreenController(source, environment: environment)
            LoomModals.skinned = { base, _ in layer ? desktop : base }
            LoomSkinHost.presentations["settings.root"] = ["kind": layer ? "layer" : "modal", "anchor": "bottom"]
            XCTAssertTrue(LoomSkinHost.present("settings.root", controller: root, in: window))
            let navigation = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomNavigationHost)
            let modal = try XCTUnwrap(navigation.modal)
            defer { modal.close() }
            if pushed { navigation.push(try LoomScreenController(source, environment: environment), false) }
            XCTAssertEqual(navigation.stack.count, pushed ? 2 : 1)
            if action == "escape" {
                if layer { window.sendEvent(escape) }
                else { panel.sendEvent(UITestBootstrap.event(.keyDown, in: panel, key: .Escape)) }
            } else {
                let chrome = try XCTUnwrap(modal.view)
                if pushed && layer {
                    let palette = theme.colors.isDark ? dayClassicPalette : nightAccentPalette
                    telegramUpdateTheme(original.withUpdatedColors(palette), animated: false)
                    XCTAssertEqual(chrome.theme.colors["modalContainer"], palette.background.cgColor)
                }
                let rect = try XCTUnwrap(chrome.pageRect(id: action))
                window.pointer = chrome.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                XCTAssertTrue(window.contentView?.hitTest(window.pointer) === chrome, action)
                func event(_ type: NSEvent.EventType) throws -> NSEvent {
                    try XCTUnwrap(NSEvent.mouseEvent(with: type, location: window.pointer, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                }
                chrome.mouseDown(with: try event(.leftMouseDown))
                chrome.mouseUp(with: try event(.leftMouseUp))
            }
            XCTAssertEqual(modal.isClosing, !pushed || action == "modal.right", action)
            if !modal.isClosing {
                XCTAssertTrue(navigation.controller === root, action)
                let page = try LoomScreenController(.screen(id: "settings.general", bundled: "Text(\"General\")"), environment: environment)
                XCTAssertTrue(LoomSkinHost.routePush(page, in: window)); XCTAssertTrue(navigation.controller === page)
                let newsSource = try String(contentsOf: LoomTestFixtures.packages.appendingPathComponent("NewsUI/Sources/NewsUI/Loom/news.pane.loom"), encoding: .utf8)
                let newsPane = try LoomScreenController(.screen(id: "news.pane", bundled: newsSource), environment: environment), chatPane = LoomNavigationHost(LoomScreenHost(), window)
                chatPane.pushInterceptor = { LoomSkinHost.routePush($0, in: window) }; chatPane.push(newsPane, false)
                newsPane.set("ready", .bool(true)); newsPane.platformView?.updateNow()
                XCTAssertTrue(chatPane.controller === newsPane, "News pane"); XCTAssertTrue(modal.isClosing, "Dismiss settings")
                XCTAssertFalse(LoomModals.controllers(in: window).contains { ($0 as? LoomNavigationHost)?.controller === newsPane })
            }
        }
    }
    func testModalsDarkenTheControlsOfTheWindowTheyDim() throws {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        (window.isReleasedWhenClosed, window.appearance) = (false, .loom(dark: false)); defer { LoomModals.closeAll(in: window); window.close() }
        let controls = try XCTUnwrap(window.standardWindowButton(.closeButton)), content = try XCTUnwrap(window.contentView)
        func present(_ host: ModalPresentable) throws -> LoomModalSheet {
            LoomScreens.present(host, for: window, style: .fade.animated(false), ordersFront: false); return try XCTUnwrap(host.modal)
        }
        func page(_ meta: String = "") throws -> LoomScreenModal { LoomScreenModal(try LoomScreenController(.binary(LoomCompiler.compile("\(meta)\nSpacer()").encoded()), environment: environment)) }
        for meta in ["meta fullScreen = true", "meta dim = false"] {
            let modal = try present(page(meta)); XCTAssertFalse(controls.effectiveAppearance.loomIsDark, meta); modal.close()
        }
        let first = try present(page()), second = try present(LoomNavigationHost(LoomScreenController(source, environment: environment), window))
        for modal in [first, second] {
            XCTAssertTrue(controls.effectiveAppearance.loomIsDark); XCTAssertFalse(content.effectiveAppearance.loomIsDark); modal.close()
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05)); XCTAssertFalse(controls.effectiveAppearance.loomIsDark)
    }
    #endif
    func testOnBackRunsInsteadOfLeavingUntilTheScreenLeavesItself() throws {
        var events: [String] = []
        let screen = try screen("back.confirm") { events.append($0) }
        _ = screen.view
        XCTAssertTrue(screen.handlesBack)
        XCTAssertFalse(screen.supportSwipes, "swipe-back would pop before the screen can ask")
        XCTAssertFalse(screen.invokeNavigationBack(), "the bar back button, Escape and the navigation's back() run on back() instead of popping")
        XCTAssertEqual(events, ["asked"])
        var allowedWhileLeaving: Bool?
        screen.popFromStack = { [weak screen] in allowedWhileLeaving = screen?.invokeNavigationBack() }
        screen.leave()
        XCTAssertEqual(allowedWhileLeaving, true, "navigate.back / ui.done leave without asking again")
        XCTAssertEqual(events, ["asked"])
        XCTAssertFalse(screen.invokeNavigationBack(), "after leaving, the hook is armed again")
    }
    func testUnsavedInputAsksOnceBeforeEveryWayOut() throws {
        let window = UITestBootstrap.window(800, 600), present = LoomAsk.presentProvider, replaces = LoomScreenController.replacesPages, libraries = LoomTelegramLibraries.registry()
        defer { (LoomAsk.presentProvider, LoomScreenController.replacesPages) = (present, replaces); LoomModals.closeAll(in: window); window.close() }
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { _ in window }, account: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }))
        var replies: [(Value) -> Void] = []
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in replies.append(reply) }
        let source = "import ui\nstate text = \"\"\nstate unsaved = false from ui.unsaved(text != \"\")\n"
        let plain = try LoomCompiler.compile(source + "Text(text)", prelude: LoomPrelude.telegram, libraries: libraries)
        let morphing = try LoomCompiler.compile("meta pageTransition = \"morph\"\n" + source + "on close() { ui.done() }\nText(text)", prelude: LoomPrelude.telegram, libraries: libraries)
        func answer(_ button: String) { if replies.isEmpty { XCTFail("no question to answer") } else { replies.removeFirst()(.record(["button": .string(button)])) } }
        var asked = 0, opened: [Int] = []
        for way in ["back", "chat", "section", "tab", "modal", "page", "stack", "escape", "morph", "window", "outside"] {
            func open() throws -> (type: (String) -> Void, leave: () -> Void, isGone: () -> Bool, finish: () -> Void) {
                let page = try LoomScreenController(.binary((way == "morph" ? morphing : plain).encoded()), environment: environment); page.libraries = libraries
                let type: (String) -> Void = { page.set("text", .string($0)); page.platformView?.updateNow(); XCTAssertEqual(page.hasUnsavedInput, !$0.isEmpty, way) }
                let host: ModalPresentable, isPage = ["back", "chat", "section", "tab"].contains(way), next = try LoomScreenController(self.source, environment: environment)
                let navigation = LoomNavigationHost(try LoomScreenController(self.source, environment: environment), window, isPrimary: way == "chat" ? { $0 === next } : way == "section" ? { _ in false } : nil)
                LoomScreenController.replacesPages = { $0 === next && way == "chat" }
                if isPage || way == "stack" { navigation._frameRect = NSRect(x: 0, y: 0, width: 400, height: 300); if isPage { window.contentView?.addSubview(navigation.view) }; navigation.loadViewIfNeeded(navigation._frameRect); navigation.push(page, false); host = navigation }
                else { host = LoomScreenModal(["modal", "window", "outside"].contains(way) ? page : try LoomScreenController(self.source, environment: environment)) }
                if !isPage { XCTAssertTrue(LoomScreens.present(host, for: window, style: .overlay.animated(false))) }
                let card = host as? LoomScreenModal
                if way != "modal" { card?.push(way == "window" ? next : page, animated: false) }
                _ = page.view; let modal = host.modal
                if let card, card.screen !== page {
                    page.readyOnce()
                    for _ in 0..<100 where card.currentPage !== page { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
                    XCTAssertTrue(card.currentPage === page, way)
                    return (type, { if way == "page" { card.close(animationType: .common) } else { _ = card.escapeKeyAction() } }, { modal!.isClosing || card.currentPage !== page }, { page.finish(.null) })
                }
                page.onResult = { [weak card] _ in card?.close(animationType: .common) }
                switch way {
                case "tab":
                    (navigation.stack.first as? LoomScreenController)?.hasUnsavedInput = true
                    return (type, { navigation.replacing(keeping: 1) { navigation.to(index: 0) } }, { navigation.controller !== page }, { page.finish(.null) })
                case "back", "chat", "section": return (type, { way == "back" ? navigation.back(animated: false) : way == "chat" ? navigation.push(next, false) : navigation.replacing { navigation.push(next, false, clearStack: true) } }, { navigation.controller !== page }, { page.finish(.null) })
                case "stack": return (type, { navigation.headerAction("close") }, { modal!.isClosing || navigation.controller !== page }, { page.finish(.null) })
                case "window": return (type, { navigation.replacing(under: [card!]) { card?.closeDirectly() } }, { modal!.isClosing }, { page.finish(.null) })
                case "outside": return (type, { asked += 1; let link = asked; LoomModals.closeAll(in: window) { opened.append(link) } }, { modal!.isClosing }, { page.finish(.null) })
                default: return (type, { card?.close(animationType: .common) }, { modal!.isClosing }, { page.finish(.null) })
                }
            }
            let clean = try open(); clean.type("a"); clean.type(""); clean.leave()
            XCTAssertTrue(replies.isEmpty && clean.isGone(), way)
            let edited = try open(); edited.type("a"); edited.leave(); edited.leave()
            XCTAssertEqual(replies.count, 1, way); XCTAssertFalse(edited.isGone(), way)
            answer("cancel"); XCTAssertFalse(edited.isGone(), way)
            edited.leave(); XCTAssertEqual(replies.count, 1, way); answer("ok"); XCTAssertTrue(edited.isGone(), way)
            let saved = try open(); saved.type("a"); saved.finish(); XCTAssertTrue(replies.isEmpty && saved.isGone(), way)
            if way == "outside" { let twice = try open(); twice.type("a"); twice.leave(); twice.leave(); XCTAssertEqual(replies.count, 1); answer("ok"); XCTAssertEqual(opened, [1, 4, 6], "one question, and what was asked for last opens") }
        }
    }
    func testSavingWhileTheDiscardQuestionIsOpenIgnoresALateAnswer() throws {
        let window = UITestBootstrap.window(800, 600), present = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = present; window.close() }
        var answer: ((Value) -> Void)?
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in answer = reply }
        for save: (LoomScreenController) -> Void in [{ $0.finish(.null) }, { $0.hasUnsavedInput = false }] {
            let page = try LoomScreenController(source, environment: environment)
            let pages = LoomNavigationHost(try LoomScreenController(source, environment: environment), window) { _ in false }
            window.contentView?.addSubview(pages.view)
            pages.push(page, false)
            page.hasUnsavedInput = true
            var left = false
            XCTAssertTrue(page.asksBeforeLeaving { left = true })
            save(page)
            try XCTUnwrap(answer)(.record(["button": .string("ok")]))
            XCTAssertFalse(left)
            XCTAssertFalse(page.asksWhenReplaced)
        }
    }
    func testAPageOnTopAsksOnlyBeforeARecordingIsLost() throws {
        let window = UITestBootstrap.window(800, 600), present = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = present; window.close() }
        var replies: [(Value) -> Void] = []
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in replies.append(reply) }
        let edited = try LoomScreenController(source, environment: environment), above = try LoomScreenController(source, environment: environment)
        let pages = LoomNavigationHost(try LoomScreenController(source, environment: environment), window) { _ in false }
        pages._frameRect = NSRect(x: 0, y: 0, width: 400, height: 300); window.contentView?.addSubview(pages.view)
        XCTAssertFalse(pages.asksWhenReplaced || pages.asksBeforeReplacing {}); pages.push(edited, false); edited.hasUnsavedInput = true
        pages.push(above, false); XCTAssertTrue(pages.controller === above && replies.isEmpty && pages.asksWhenReplaced)
        XCTAssertTrue(pages.asksBeforeReplacing {}, "the page below would be lost"); replies.removeFirst()(.record(["button": .string("ok")]))
        XCTAssertTrue(pages.asksBeforeReplacing {}, "nothing opened, so the text is still unsaved"); replies.removeFirst()(.record(["button": .string("cancel")]))
        above.leavingQuestion = { isReplaced in isReplaced ? nil : { answer in replies.append { answer($0 == .null) } } }
        pages.push(edited, false); XCTAssertTrue(pages.controller === above && replies.count == 1)
        replies.removeFirst()(.null); XCTAssertTrue(pages.controller === edited)
        pages.replacing(keeping: 1, dropping: true) {}; replies.removeLast()(.record(["button": .string("cancel")])); XCTAssertTrue(pages.controller === edited, "Cancel keeps the page")
        pages.replacing(keeping: 1, dropping: true) {}; replies.removeLast()(.record(["button": .string("ok")])); XCTAssertEqual(pages.stack.count, 1, "Discard drops what was asked about")
    }
    private func fieldPage(_ path: String) throws -> (LoomScreenController, (Bool) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { _ in nil }, account: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }))
        let file = LoomTestFixtures.packages.appendingPathComponent(path)
        let page = try compiledPage(file.deletingPathExtension().lastPathComponent, String(contentsOf: file, encoding: .utf8), libraries: libraries)
        return (page, { page.platformView?.updateNow(); XCTAssertEqual(page.hasUnsavedInput, $0) })
    }
    func testACaptionChangedOnTheStoryShareWindowCountsAsUnsaved() throws {
        let (page, shows) = try fieldPage("StoriesUI/Sources/StoriesUI/Loom/stories.privacy.loom")
        page.set("caption", "Sunset")
        _ = page.view; shows(false)
        page.set("caption", "Sunset at the pier"); shows(true)
        page.set("caption", "Sunset"); shows(false)
    }
    func testATypedPriceOfPaidMediaCountsAsUnsaved() throws {
        let (page, shows) = try fieldPage("PreviewSenderUI/Sources/PreviewSenderUI/Loom/media.paidprice.loom")
        _ = page.view; shows(false)
        page.set("amount", "25"); shows(true)
        page.set("amount", ""); shows(false)
    }
    func testEveryWindowWithAFieldSaysWhatHappensToUnsavedText() throws {
        let silent = [
            "one short line": "alerts.modal calls.groupsettings channel.groupemojipack",
            "a search, a code or a secret": "passkeys.setup_email peerinfo.agentpicker peerinfo.agentprovider.key settings.twostep settings.twostep.entry settings.twostep.reset stars.marketplace",
            "the profile answers in Swift, by what its Done would send": "peer.info.edit.card",
            "a line beside the main choice": "calls.groupcall developer.workspace share.modal translate.modal",
        ]
        let field = #"\b(Plain|Rich)?TextInput\(|\bProfileEditorInput\(|\b(Rich)?InputRow\(|\bSocketInput\(|"kind": "(input|rich|note|instructions)""#
        var found: Set<String> = []
        for sources in try LoomTestFixtures.packages.children().map({ $0.appendingPathComponent("Sources") }) {
            for file in try sources.children().flatMap({ try $0.appendingPathComponent("Loom").children() }) where file.pathExtension == "loom" && !["test", "mock"].contains(file.deletingPathExtension().pathExtension) {
                let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                guard lines.contains(where: { $0.hasPrefix("title ") || $0.hasPrefix("meta presentation = \"modal\"") || $0.hasPrefix("meta done ") || $0.contains("ProfileEditorInput(") }),
                      lines.contains(where: { !$0.hasPrefix("component ") && $0.range(of: field, options: .regularExpression) != nil }), !lines.contains(where: { $0.hasPrefix("state unsaved = false from ui.unsaved(") }) else { continue }
                found.insert(file.deletingPathExtension().lastPathComponent)
            }
        }
        XCTAssertEqual(found.sorted(), silent.values.flatMap { $0.components(separatedBy: " ") }.sorted())
    }
    func testEscapeGoesToOnKeyOnPushedScreensOnly() throws {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("ui.pass") { _, call in
            guard let view = call.origin as? LoomPlatformView else { return }
            LoomScreenController.owner(of: view)?.passKey()
        }
        var events: [String] = []
        for modal in [false, true] {
            let page = try screen("escape.keys") { events.append($0) }
            page.libraries = libraries; page.isModalScreen = modal
            _ = page.view
            if !modal {
                XCTAssertEqual(page.escapeKeyAction(), .invoked)
                XCTAssertEqual(events, ["left"])
            }
            XCTAssertEqual(page.escapeKeyAction(), .rejected)
            XCTAssertEqual(events, ["left"])
        }
    }
    func testScreenCanPassBackKeysThroughWithoutChangingOtherBackActions() throws {
        for pass in [false, true] {
            let document = try LoomCompiler.compile((pass ? "meta backKeyPassThrough = true\n" : "") + "Spacer()")
            let page = try LoomScreenController(.binary(document.encoded()), environment: environment)
            XCTAssertFalse(page.handlesBack)
            XCTAssertTrue(page.invokeNavigationBack())
            XCTAssertTrue(page.supportSwipes)
            XCTAssertEqual(page.backKeyAction(), pass ? .invokeNext : .rejected)
            XCTAssertEqual(page.escapeKeyAction(), .rejected)
        }
    }
    private func desktopPresentations() throws -> [String: Value] {
        let file = LoomTestFixtures.packages.deletingLastPathComponent().appendingPathComponent("skins/tdesktop/style.json")
        let data = try Data(contentsOf: file)
        guard case let .record(style)? = LoomJSON.decodeUTF8(data, maxBytes: data.count, maxNodes: data.count),
              case let .record(presentations)? = style["presentations"] else { throw CocoaError(.coderReadCorrupt) }
        return presentations.dictionary
    }
    private func compiledPage(_ id: String, _ source: String, libraries: LoomLibraries = LoomTelegramLibraries.registry(), document: Document? = nil, removed: ((String) -> Void)? = nil) throws -> LoomScreenController {
        let page = try LoomScreenController(.screen(id: id, bundled: source), environment: environment); page.libraries = libraries; page.onEvent = { name, _ in if name == "gone" { removed?(id) } }
        page.replaceDocument(try document ?? LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app))
        page.readyOnce(); return page
    }
    func testSwitchDesktopToBuiltinAndBackFromAppearanceModal() throws {
        let window = UITestBootstrap.window(800, 600); defer { LoomModals.closeAll(in: window); window.close() }
        let chrome = try setupChrome(height: 62); LoomSkinHost.official = true
        let desktop = try desktopPresentations(), empty = LoomScreenHost(), frame = try XCTUnwrap(window.contentView).bounds
        let navigation = LoomNavigationHost(empty, window); navigation._frameRect = frame; window.contentView?.addSubview(navigation.view); navigation.loadViewIfNeeded(frame)
        let settings = "settings.root", root = #"title "Settings""# + "\non removed() { emit(\"gone\") }\nVStack { Text(\"Settings\") }"; var told: [String] = []
        let appearance = try compiledPage("settings.appearance", "title \"Appearance\"\nmeta accountInfoTitle = \"Chat Settings\"\non removed() { emit(\"gone\") }\nmeta boxHeaderHeight = 62\nstate selected = \"coral\"\nScrollView { VStack(spacing: 12) { for i in range(30) key i { Text(\"Row\").frame(height: 40).id(\"row-\\(i)\") } } }.fillWidth().fillHeight().id(\"scroll\")") { told.append($0) }
        var tab: String?, scrolled: CGFloat = 0
        func rowPlace() throws -> CGFloat { let page = try XCTUnwrap(appearance.platformView); page.updateNow(); return try XCTUnwrap(page.pageRect(id: "row-20")).maxY - XCTUnwrap(page.pageRect(id: "scroll")).minY }
        func apply(_ useDesktop: Bool) {
            LoomSkinHost.tokens = useDesktop ? ["accountInfoLayout": 1] : [:]
            LoomSkinHost.presentations = useDesktop ? desktop : [:]
            LoomSkinHost.split = useDesktop ? LoomRecord(["navigationTabHeight": .int(0)]) : nil
            LoomModals.skinned = { base, _ in useDesktop ? chrome : base }
        }
        func switchSkin(_ useDesktop: Bool) throws {
            LoomAppearance.change {
                apply(useDesktop)
                LoomSkinHost.rebuildPresentation(in: window, navigation: navigation, host: (
                    activeTab: tab, hasTab: { $0 == settings }, selectTab: { tab = $0; navigation.push(LoomScreenHost(), false) }, selectDefaultTab: { tab = nil },
                    makeTabRoot: { id in id == settings ? try? self.compiledPage(id, root) { told.append($0) } : nil }))
            }
            XCTAssertEqual(tab, useDesktop ? nil : settings); XCTAssertEqual(navigation.stack.count, useDesktop ? 1 : 2)
            XCTAssertEqual(LoomModals.has(in: window), useDesktop); XCTAssertEqual(appearance.navigationBarSurface?.isHidden, useDesktop)
            XCTAssertEqual(try rowPlace(), scrolled - (useDesktop ? 0 : 62 - 50), accuracy: 1)
            XCTAssertEqual(appearance.slotValue("selected"), .string("violet"))
        }
        func checkBox(_ box: LoomNavigationHost) {
            XCTAssertEqual(LoomModals.controllers(in: window).count, 1); XCTAssertEqual(box.stack.count, 2)
            XCTAssertTrue(box.controller === appearance && appearance.navigationController === box)
            let header = box.modal?.values["header"].flatMap { try? LoomRecordFields($0) }; XCTAssertEqual(header?["title"], "Chat Settings"); XCTAssertNotNil(header?["left"]); XCTAssertTrue(navigation.controller === empty)
        }
        apply(true); XCTAssertTrue(try LoomSkinHost.present(settings, controller: compiledPage(settings, root) { told.append($0) }, in: window))
        let box = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomNavigationHost); box.push(appearance, false); checkBox(box)
        XCTAssertEqual(try LoomScreenModal(compiledPage("alerts.modal", root)).background, box.background)
        let resting = try rowPlace(); XCTAssertEqual(appearance.platformView?.reveal(id: "row-20", animated: false, flash: false), true); scrolled = try rowPlace(); XCTAssertGreaterThan(resting - scrolled, 100)
        appearance.set("selected", .string("violet"))
        try switchSkin(false); RunLoop.main.run(until: Date().addingTimeInterval(0.3)); XCTAssertTrue(LoomModals.controllers(in: window).isEmpty)
        XCTAssertEqual(appearance.defaultBarTitle, "Appearance")
        XCTAssertTrue(navigation.controller === appearance && appearance.navigationController === navigation)
        try switchSkin(true); let restored = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomNavigationHost); checkBox(restored)
        XCTAssertEqual(told, [settings]); restored.back(animated: false); XCTAssertEqual(restored.stack.count, 1); XCTAssertEqual(told, [settings, "settings.appearance"])
        XCTAssertEqual((restored.controller as? LoomScreenController)?.screenId, settings); restored.push(appearance, false); restored.modal?.close(animationType: .none)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05)); XCTAssertEqual(told, [settings, "settings.appearance", "settings.appearance", settings])
    }
    func testAPageFitsItsSheetAndShowsWhatLiesAboveItsList() throws {
        let window = UITestBootstrap.window(800, 700); defer { LoomModals.closeAll(in: window); window.close() }
        let chrome = try setupChrome(height: 56); LoomSkinHost.official = true
        LoomSkinHost.presentations = try desktopPresentations(); LoomModals.skinned = { _, _ in chrome }
        let members = try LoomScreenBuild.binary(at: LoomTestFixtures.packages.appendingPathComponent("FeatureScreensUI/Sources/FeatureScreensUI/Loom/create.group.members.loomb"), profile: .telegram)
        let page = try compiledPage("group.create", "Text(\"Members\")", document: Document(data: members))
        XCTAssertTrue(LoomSkinHost.present("group.create", controller: page, in: window))
        XCTAssertEqual([page.view.frame.size, page.navigationController?.view.frame.size], [CGSize](repeating: CGSize(width: 364, height: 540), count: 2))
        window.contentView?.setFrameSize(CGSize(width: 800, height: 400))
        let low = page.view.frame.size
        window.contentView?.setFrameSize(CGSize(width: 800, height: 700))
        XCTAssertLessThan(low.height, 400)
        XCTAssertEqual([low.width, page.view.frame.height], [364, 540])
        let folder = try compiledPage("settings.folders.folder", "title \"Folder\"\nmeta done = \"Done\"\nmeta button = \"Save\"\nmeta buttonState = \"bar\"\nmeta cancelButton = \"Cancel\"\nstate bar = [:]\nText(\"Folder\")")
        XCTAssertTrue(LoomSkinHost.present("settings.folders.folder", controller: folder, in: window)); XCTAssertEqual(LoomModals.controllers(in: window).count, 2)
        let box = try XCTUnwrap(folder.navigationController), record = try XCTUnwrap(box.modal), height = try XCTUnwrap(record.footer?["height"])
        XCTAssertEqual([record.footer?["label"], record.footer?["cancel"], try LoomRecordFields(record.values["header"])["right"]], ["Save", "Cancel", nil])
        folder.set("bar", ["title": "Create"]); RunLoop.main.run(until: Date().addingTimeInterval(0.1)); XCTAssertEqual(record.footer?["label"], "Create")
        box.push(try compiledPage("peerinfo.media", "Text(\"Media\")"), false); XCTAssertEqual(record.footer?["height"]?.asDouble, 0); box.back(animated: false); XCTAssertEqual(record.footer?["height"], height)
    }
    #if os(macOS)
    func testDesktopProfileModalChannelTapClosesModalAndOpensInMainPane() throws {
        let window = UITestBootstrap.window(800, 600); defer { LoomModals.closeAll(in: window); window.close() }
        let chrome = try setupChrome(height: 62); LoomSkinHost.official = true
        LoomSkinHost.presentations = try desktopPresentations(); LoomModals.skinned = { _, _ in chrome }
        let main = LoomNavigationHost(LoomScreenHost(), window), frame = try XCTUnwrap(window.contentView).bounds
        main._frameRect = frame; main.pushInterceptor = { LoomSkinHost.routePush($0, in: window) }
        window.rootViewController = main; window.contentView?.addSubview(main.view); main.loadViewIfNeeded(frame)
        let profile = try compiledPage("peerinfo.root", "VStack { Button { Text(\"Channel\") }.onTap { emit(\"openChannel\") }.id(\"channel\") }")
        let subpage = try compiledPage("peerinfo.media", "VStack { Text(\"Media\") }")
        let channel = try compiledPage("chat.screen", "meta column = true\nVStack { Text(\"Channel Chat\") }")
        XCTAssertTrue(LoomSkinHost.present("peerinfo.root", controller: profile, in: window))
        let box = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomNavigationHost)
        profile.onEvent = { name, _ in if name == "openChannel" { box.push(channel, false) } }
        box.push(subpage, false); XCTAssertEqual(box.stack.count, 2); XCTAssertTrue(LoomModals.has(in: window))
        box.back(animated: false)
        let view = try XCTUnwrap(profile.platformView), rect = try XCTUnwrap(view.pageRect(id: "channel")), pt = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        func click(_ kind: NSEvent.EventType) throws -> NSEvent { try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: pt, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)) }
        view.mouseDown(with: try click(.leftMouseDown)); view.mouseUp(with: try click(.leftMouseUp))
        XCTAssertFalse(LoomModals.has(in: window)); XCTAssertTrue(LoomModals.controllers(in: window).isEmpty)
        XCTAssertTrue(main.controller === channel && channel.navigationController === main)
    }

    func testNoSurfaceKeepsLightMaterialUnderDarkThemeAcrossTransitions() throws {
        let original = theme, savedGlass = (System.liquidGlass, System.blurEnabled, LoomSkinHost.windowMaterial, LoomModals.makeContext, LoomWindowScale.shared.percent)
        defer {
            (System.liquidGlass, System.blurEnabled, LoomSkinHost.windowMaterial, LoomModals.makeContext) = (savedGlass.0, savedGlass.1, savedGlass.2, savedGlass.3)
            LoomWindowScale.shared.setPercent(savedGlass.4)
        }
        let chrome = try setupChrome(height: 52); LoomSkinHost.official = true
        let light = original.withUpdatedColors(dayClassicPalette), dark = original.withUpdatedColors(darkPalette)
        func loomTheme(_ p: ColorPalette) -> LoomTheme {
            var t: LoomTheme = p.isDark ? .dark : .light
            for (k, c) in [("background", p.background), ("card", p.background), ("listBackground", p.listBackground), ("text", p.text), ("secondary", p.grayText), ("separator", p.border), ("accent", p.accent)] { t.colors[k] = c.cgColor }
            return t
        }
        func makeContext() -> LoomUIContext {
            var context = LoomUIContext(theme: loomTheme(theme.colors), localize: { $0 })
            context.makeGlass = { Platform.current.glass.loomSurface($0, palette: { TelegramTheme.presentation.colors }) }
            context.makeGlassGroup = { Platform.current.glass.loomGroup(spacing: $0) }
            return context
        }
        telegramUpdateTheme(light, animated: false)
        let tracking = LoomUIEnvironment(themeKey: { ObjectIdentifier(theme) }, retheme: { $0.theme = loomTheme(theme.colors) }, makeContext)
        LoomModals.makeContext = makeContext
        let window = UITestBootstrap.window(760, 520); defer { LoomModals.closeAll(in: window); window.close() }
        LoomWindowScale.shared.install(on: window, percent: 100) { _ in NSRect(x: 0, y: 0, width: 1920, height: 1080) }
        telegramUpdateTheme(dark, window: window, animated: false)
        let source = "import ui\nmeta background = \"background\"\nHStack(spacing: 0) { SidebarFolderSurface { VStack(spacing: 8) { Text(\"All Chats\").color(.text); Text(\"Unread\").color(.secondary); Text(\"macOS\").color(.secondary) }.padding(top: 16, h: 6) }.frame(width: 80).fillHeight().id(\"sidebar\"); VStack(spacing: 12) { HStack(spacing: 8) { ZStack { Text(\"Vibrancy\").color(.text) }.frame(width: 240, height: 42).backdrop(material: \"window\").cornerRadius(12).id(\"vibrancy\"); GlassButton(image: \"icon.glassClose\").id(\"close\") }; ContentCard(variant: .widget) { VStack(spacing: 10) { Label(text: \"Appearance\", role: .headline); Label(text: \"System  Dark  Light\", role: .note, tone: .secondary) }.padding(16) }.id(\"tips\"); Spacer(); TabBarCapsule(width: 220) { Text(\"Chats   Settings\").color(.text).padding(h: 18, v: 12) }.id(\"tabbar\") }.padding(16).grow().fillHeight() }.fillWidth().fillHeight()"
        let screen = try LoomScreenController(.binary(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry()).encoded()), environment: tracking)
        screen._frameRect = try XCTUnwrap(window.contentView).bounds
        window.contentView?.addSubview(screen.view); screen.loadViewIfNeeded(screen._frameRect)
        let modalScreen = try LoomScreenController(.binary(try LoomCompiler.compile("title \"Appearance\"\nmeta presentation = \"modal\"\nmeta closeButton = true\nmeta width = 260\nmeta height = 140\nScreen { Text(\"Theme\") }", prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry()).encoded()), environment: tracking)
        modalScreen.isModalScreen = true
        let modalController = LoomScreenModal(modalScreen)
        LoomScreens.present(modalController, for: window, style: .fade.animated(false))
        func collect<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] { ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { collect($0, type) } }
        func luminance(_ color: CGColor) -> CGFloat {
            guard let rgb = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, rgb.count >= 3 else { return 1 }
            return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
        }
        func verify(dark expectedDark: Bool, _ label: String) throws {
            let root = try XCTUnwrap(window.contentView); root.layoutSubtreeIfNeeded()
            for view in collect(root, LoomPlatformView.self).compactMap({ $0 as? any LoomPageView }) { view.updateNow(); XCTAssertEqual(view.theme.isDark, expectedDark, label) }
            XCTAssertEqual(window.appearance?.glassAppearance, expectedDark ? .forceDark : .forceLight, label)
            let list = collect(root, MacGlassSurface.self)
            XCTAssertGreaterThanOrEqual(list.count, 5, label)
            for surface in list {
                XCTAssertEqual(surface.forceAppearance, expectedDark ? .forceDark : .forceLight, label)
                XCTAssertEqual(surface.effectView.appearance?.glassAppearance, expectedDark ? .forceDark : .forceLight, label)
                if #available(macOS 26.0, *), let glass = surface.effectView as? NSGlassEffectView {
                    if glass.responds(to: Selector(("set_adaptiveAppearance:"))) { XCTAssertEqual(glass.value(forKey: "_adaptiveAppearance") as? Int, expectedDark ? 2 : 1, label) }
                    if let tint = glass.tintColor?.cgColor { if expectedDark { XCTAssertLessThan(luminance(tint), 0.35, label) } else { XCTAssertGreaterThan(luminance(tint), 0.65, label) } }
                } else if let visual = surface.effectView as? NSVisualEffectView { XCTAssertEqual(visual.material, expectedDark ? .hudWindow : .titlebar, label) }
                else if let bg = surface.effectView.layer?.backgroundColor, bg.alpha > 0.5 {
                    if expectedDark { XCTAssertLessThan(luminance(bg), 0.35, label) } else { XCTAssertGreaterThan(luminance(bg), 0.65, label) }
                }
            }
        }
        try verify(dark: true, "launch-dark")
        LoomPlatformView.replaceAppearance { telegramUpdateTheme(light, window: window, animated: false) }; try verify(dark: false, "theme-light")
        LoomPlatformView.replaceAppearance { telegramUpdateTheme(dark, window: window, animated: false) }; try verify(dark: true, "theme-dark")
        for (desktop, isDark, name) in [(true, true, "skin-desktop-dark"), (false, true, "skin-builtin-dark"), (false, false, "skin-builtin-light"), (false, true, "skin-builtin-dark-2")] {
            LoomPlatformView.replaceAppearance {
                LoomSkinHost.windowMaterial = desktop ? "classic" : nil
                LoomSkinHost.applyWindowEffects(allowGlass: true, allowBlur: true)
                LoomModals.skinned = { base, _ in desktop ? chrome : base }
                telegramUpdateTheme(isDark ? dark : light, window: window, animated: false)
                LoomSkinHost.refresh(tracking.resolver)
            }
            try verify(dark: isDark, name)
        }
        LoomWindowScale.shared.setPercent(125); try verify(dark: true, "scale-125-dark")
        LoomWindowScale.shared.setPercent(100); try verify(dark: true, "scale-100-dark")
    }
    #endif
}

private extension URL {
    func children() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: self, includingPropertiesForKeys: nil)
    }
}
