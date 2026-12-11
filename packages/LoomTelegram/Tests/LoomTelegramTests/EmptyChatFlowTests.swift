import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class EmptyChatFlowTests: XCTestCase {
    private let legacyBehaviour = [
        "Read the saved tips preference on load, toggle the ordinary pane and persist each new value.",
        "Hidden Space always starts on its leading card, with no toggle or preference writes.",
        "Wait for the carousel's first card even when tips are hidden.",
        "Clear the selected conversation each time the pane is shown, including after returning to it.",
        "Command-F opens unfiltered global search, and Left and Right page the existing carousel even when hidden.",
        "Escape and keys unrelated to the pane pass through.",
        "Use the theme's illustrated or flat/bubbled placeholder and its localized description while keeping the pane clear over the window-wide backdrop.",
        "Give the top-trailing glass control a localized Show Tips or Close label; center the 370-point carousel on whole points.",
        "Keep the legacy .medium responder priority: MajorNavigationController registers its Escape, Return, Left and Right handlers at the empty pane's priority, and at .low the chat list's later Escape handler focused search instead of closing the open chat."
    ]

    private final class Flow {
        var preference: Bool
        var publishReady: ((Value) -> Void)?
        var publishAppearance: ((Value) -> Void)?
        var publishOnStage: ((Value) -> Void)?
        var saves: [Value] = []
        var actions: [String] = []
        var sourceStarts: [String] = []
        var sourceStops: [String] = []

        init(preference: Bool) {
            self.preference = preference
        }

        func screen(hiddenSpace: Bool = false) throws -> LoomRuntime {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("emptyChat.tipsPreference") { [weak self] _, _, update in
                guard let self else { return {} }
                self.sourceStarts.append("tipsPreference")
                update(.bool(self.preference))
                return { [weak self] in self?.sourceStops.append("tipsPreference") }
            }
            libraries.implementSource("emptyChat.carouselReady") { [weak self] _, _, update in
                self?.sourceStarts.append("carouselReady")
                self?.publishReady = update
                return { [weak self] in self?.sourceStops.append("carouselReady") }
            }
            libraries.implementSource("emptyChat.appearance") { [weak self] _, _, update in
                self?.sourceStarts.append("appearance")
                self?.publishAppearance = update
                return { [weak self] in self?.sourceStops.append("appearance") }
            }
            libraries.implementSource("emptyChat.onStage") { [weak self] _, _, update in
                self?.sourceStarts.append("onStage")
                self?.publishOnStage = update
                return { [weak self] in self?.sourceStops.append("onStage") }
            }
            libraries.implementAction("emptyChat.saveTipsPreference") { [weak self] args, _ in
                self?.saves.append(contentsOf: args)
                self?.preference = args[0].isTruthy
            }
            for action in ["clearSelection", "search", "previousTip", "nextTip"] {
                libraries.implementAction("emptyChat." + action) { [weak self] args, _ in
                    XCTAssertEqual(args, [])
                    self?.actions.append(action)
                }
            }
            libraries.implementAction("ui.pass") { [weak self] _, _ in self?.actions.append("pass") }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let path = root.appendingPathComponent("WidgetUI/Sources/WidgetUI/Loom/widget.emptychat.loom")
            let compiled = try LoomCompiler.compile(String(contentsOf: path, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let runtime = LoomRuntime(document: try Document(data: compiled.encoded()), initialState: ["hiddenSpace": .bool(hiddenSpace)], libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        _ = runtime.flush()
        let control = try XCTUnwrap(element(id, in: runtime.root))
        runtime.perform(action: try XCTUnwrap(control.style.onTap), on: control)
        _ = runtime.flush()
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    func testOrdinaryPaneTogglesAndRestoresSavedPreference() throws {
        let flow = Flow(preference: false)
        let runtime = try flow.screen()
        XCTAssertEqual(runtime.value(of: "prefersTips"), .bool(false), legacyBehaviour[0])
        XCTAssertNil(element("tipsCarousel", in: runtime.root))
        XCTAssertEqual(element("toggleTips", in: runtime.root)?.style.accessibilityLabel, "VoiceOver.Common.ShowTips")

        try tap("toggleTips", in: runtime)
        XCTAssertEqual(runtime.value(of: "prefersTips"), .bool(true))
        XCTAssertEqual(element("tipsCarousel", in: runtime.root)?.style.image, "widgetEmptyChat:carousel")
        XCTAssertEqual(element("toggleTips", in: runtime.root)?.style.accessibilityLabel, "VoiceOver.Common.Close")
        XCTAssertEqual(flow.saves, [.bool(true)])
        XCTAssertNotNil(element("tipsCarousel", in: try flow.screen().root))

        try tap("toggleTips", in: runtime)
        XCTAssertEqual(runtime.value(of: "prefersTips"), .bool(false))
        XCTAssertNil(element("tipsCarousel", in: runtime.root))
        XCTAssertEqual(flow.saves, [.bool(true), .bool(false)])
    }

    func testHiddenSpaceForcesCarouselAndRejectsToggle() throws {
        let flow = Flow(preference: false)
        let runtime = try flow.screen(hiddenSpace: true)
        XCTAssertNotNil(element("tipsCarousel", in: runtime.root), legacyBehaviour[1])
        XCTAssertNil(element("toggleTips", in: runtime.root))
        XCTAssertTrue(runtime.handle("toggleTips"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "prefersTips"), .bool(false))
        XCTAssertTrue(flow.saves.isEmpty)
        XCTAssertTrue(runtime.handle("key", [.string("right")]))
        XCTAssertEqual(flow.actions, ["nextTip"])
    }

    func testReadinessAndSubscriptionsWithTipsHidden() throws {
        let flow = Flow(preference: false)
        var runtime: LoomRuntime? = try flow.screen()
        let sources = ["appearance", "carouselReady", "onStage", "tipsPreference"]
        XCTAssertEqual(flow.sourceStarts.sorted(), sources, legacyBehaviour[2])
        XCTAssertEqual(runtime?.value(of: "carouselReady"), .bool(false))
        XCTAssertNil(element("tipsCarousel", in: try XCTUnwrap(runtime?.root)))
        flow.publishReady?(.bool(true))
        _ = runtime?.flush()
        XCTAssertEqual(runtime?.value(of: "carouselReady"), .bool(true))
        runtime = nil
        XCTAssertEqual(flow.sourceStops.sorted(), sources)
    }

    func testSelectionClearsOnlyWhenPaneComesOnStage() throws {
        let flow = Flow(preference: true)
        let runtime = try flow.screen()
        XCTAssertTrue(flow.actions.isEmpty, legacyBehaviour[3])
        for onStage in [true, true, false, true] {
            flow.publishOnStage?(.bool(onStage))
            _ = runtime.flush()
        }
        XCTAssertEqual(flow.actions, ["clearSelection", "clearSelection"])
        XCTAssertEqual(runtime.value(of: "onStage"), .bool(true))
    }

    func testShortcutDelegationAndPassThroughInBothOrdinaryStates() throws {
        for preference in [false, true] {
            let flow = Flow(preference: preference)
            let runtime = try flow.screen()
            for name in ["search", "left", "right", "delete", "return"] {
                XCTAssertTrue(runtime.handle("key", [.string(name)]))
            }
            XCTAssertFalse(runtime.handle("escape"), legacyBehaviour[5])
            XCTAssertEqual(flow.actions, ["search", "previousTip", "nextTip", "pass", "pass"], legacyBehaviour[4])
            XCTAssertEqual(runtime.value(of: "prefersTips"), .bool(preference))
            XCTAssertTrue(flow.saves.isEmpty)
        }
    }

    func testAppearanceSwitchesWithoutChangingTipState() throws {
        let flow = Flow(preference: false)
        let runtime = try flow.screen()
        XCTAssertEqual(runtime.document.meta["background"], .string("clear"), legacyBehaviour[6])
        XCTAssertNil(element("emptyIllustration", in: runtime.root), legacyBehaviour[6])
        XCTAssertNil(element("emptyWallpaper", in: runtime.root))
        XCTAssertEqual(element("emptyMessage", in: runtime.root)?.style.text, "EmptyPeer.Description")
        XCTAssertNil(element("emptyMessage", in: runtime.root)?.style.background)

        flow.publishAppearance?(.record(["background": .string("plain"), "bubbled": .bool(true)]))
        _ = runtime.flush()
        XCTAssertNotNil(element("emptyIllustration", in: runtime.root))
        XCTAssertNil(element("emptyWallpaper", in: runtime.root))
        XCTAssertEqual(element("emptyMessage", in: runtime.root)?.style.text, "EmptyPeer.Description")

        flow.publishAppearance?(.record(["background": .string("background"), "bubbled": .bool(true)]))
        _ = runtime.flush()
        XCTAssertNil(element("emptyIllustration", in: runtime.root))
        XCTAssertNil(element("emptyWallpaper", in: runtime.root))
        XCTAssertEqual(element("emptyMessage", in: runtime.root)?.style.background, .token("emptyChatService"))
        XCTAssertEqual(runtime.value(of: "prefersTips"), .bool(false))
        XCTAssertNotNil(element("emptyPlaceholder", in: runtime.root))
    }

    func testPaneKeepsTheLegacyMediumResponderPriority() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let bundled = root.appendingPathComponent("WidgetUI/Sources/WidgetUI/Loom/widget.emptychat.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: bundled, profile: .telegram))
        XCTAssertEqual(document.meta["priority"], .string("medium"), legacyBehaviour[8])
    }

    func testPaneGeometryAndToggleAccessibility() throws {
        let flow = Flow(preference: true)
        let runtime = try flow.screen()
        let size = CGSize(width: 561, height: 551)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        engine.layout(runtime.root, in: size)
        let carousel = try XCTUnwrap(element("tipsCarousel", in: runtime.root))
        XCTAssertEqual(carousel.frame.size, CGSize(width: 561, height: 370), legacyBehaviour[7])
        XCTAssertEqual(carousel.frame.minY, 91, legacyBehaviour[7])
        let toggle = try XCTUnwrap(element("toggleTips", in: runtime.root))
        XCTAssertEqual(frameInRoot(toggle), CGRect(x: 509, y: 12, width: 40, height: 40), legacyBehaviour[7])
        XCTAssertEqual(toggle.style.accessibilityLabel, "VoiceOver.Common.Close", legacyBehaviour[7])
    }

    private final class FixedMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: min(120, maxWidth), height: 16) }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 16, height: 16) }
    }
}
