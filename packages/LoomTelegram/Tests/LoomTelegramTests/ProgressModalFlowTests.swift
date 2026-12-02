import XCTest
import LoomCore
import LoomTelegram
import LoomCompiler

final class ProgressModalFlowTests: XCTestCase {
    static let legacyBehaviours: [String] = [
        "1. showModalProgress box: 80x80 blur (cornerRadius 20, light or dark material by theme, clear modal background, no dim, contentBelowBackground, scaleCenter) around a 32x32 spinner. [loom: testProgressModeRenders80x80BlurredSpinnerAndCancelsOnce]",
        "2. showModalProgress presents only after timeout (default 1 s), polling shouldPresent every 0.25 s, and never once the wrapped signal finished. [swift: ProgressModal.swift showModalProgress, ProgressModalExternal branch]",
        "3. showModalProgress forwards next values, closes on error, completion or disposal and disposes the operation when disposeAfterComplete is true. [swift: ProgressModal.swift showModalProgress; the close reaches the screen as dismiss, testProgressDismissDoesNotCancelSignal]",
        "4. Closing the progress box early (Escape, outside click, closeAll) cancels the wrapped signal once; a second close does nothing. [loom: testProgressModeRenders80x80BlurredSpinnerAndCancelsOnce; Escape and outside click route to cancel in ProgressModalLoomLibrary.present]",
        "5. showModalSuccess without text: 80x80 blur (cornerRadius 10, drawn by the document as a light or dark backdrop material) with the caller's icon centred at its backing size; the background argument is ignored as in legacy. [loom: testSuccessIconOnlyAndWithCaptionAndLinks]",
        "6. showModalSuccess with text: width 100 + text width, height max(icon + 20, text + 20), icon at x 20 and text 20 pt after it, both centred vertically; caption links run the caller's TextViewLayout processURL. [loom: testSuccessIconOnlyAndWithCaptionAndLinks]",
        "7. showModalSuccess presents at once, closes when the caller disposes early and closes and completes after delay; any click or key closes it and passes the event through (redirectMouseAfterClosing). [swift: ProgressModal.swift showModalSuccess; LoomModalView options]",
        "8. showModalText toast: overlay glass drawn by the document (tint background at 0.9, forceDark uses the dark palette, white text and dark glass), corner radius min(height / 2, 20), light theme shadow (radius 8, y -2, 0.12) and 1 px border (text at 0.12), none in dark. [loom: testTextModalDrawsGlassBorderAndShadow]",
        "9. showModalText title: one line, medium 14 (bold when forceDark), 5 pt above the markdown text; trailing medium 13 link-coloured button with 1.03 press scale and 10 pt padding. [loom: testTextModalLayoutTitleButtonThemeAndSingleFireCallbacks]",
        "10. showModalText pointer presses: the button runs callback(\"action\"), and the body overlay, including markdown links, runs callback(\"\"). Both dismiss the toast. Accessibility activation invokes the matching body or button callback or the link target without dismissing. [loom: testTextModalLayoutTitleButtonThemeAndSingleFireCallbacks, testTextModalLinkTapBodyTapAndNoCallbackBodyTap]",
        "11. showModalText follows theme changes and recenters the initial pane when its parent resizes. It auto-closes after clamp(words * 60 / 180 / 6, 5, 10) seconds, and onPresented hands the caller a closer (WalletUIIntegration closes the submission notice with it). [swift: ProgressModalLoomLibrary.Session refreshTheme, ProgressModal.swift showModalText]",
        "12. Without a Loom presenter (share extension, labs) showModalProgress and showModalSuccess present nothing and the wrapped signal still flows; showModalText falls back to the TGUIKit TextAndLabelModalController through presentLegacyText. [swift: ProgressModal.swift showModalProgress, showModalSuccess, showModalText]",
    ]

    func testProgressModeRenders80x80BlurredSpinnerAndCancelsOnce() throws {
        let screen = try Screen(initial: Self.progressRecord(isDark: false))
        XCTAssertEqual(screen.document.meta["background"], .string("clear"))
        XCTAssertEqual(screen.document.meta["acceptsFocus"], .bool(false))

        let box = try XCTUnwrap(screen.element("progress"))
        XCTAssertEqual(box.style.width, 80)
        XCTAssertEqual(box.style.height, 80)
        XCTAssertEqual(box.style.cornerRadius, 20)
        XCTAssertEqual(box.style.backdrop, .record(["material": .string("light")]))

        let spinner = try XCTUnwrap(screen.element("spinner"))
        XCTAssertEqual(spinner.kind, .spinner)
        XCTAssertEqual(spinner.style.width, 32)
        XCTAssertEqual(spinner.style.height, 32)
        XCTAssertNil(screen.element("success"))
        XCTAssertNil(screen.element("toast"))

        screen.push(Self.progressRecord(isDark: true))
        XCTAssertEqual(screen.element("progress")?.style.backdrop, .record(["material": .string("dark")]))

        XCTAssertTrue(screen.runtime.handle("cancel"))
        XCTAssertEqual(screen.runtime.value(of: "dismissed"), .bool(true))
        XCTAssertEqual(screen.calls.entries, [
            Call("progressModal.state"),
            Call("progressModal.cancel"),
            Call("ui.done", [.string("cancel")]),
        ])

        XCTAssertTrue(screen.runtime.handle("cancel"))
        XCTAssertTrue(screen.runtime.handle("dismiss"))
        XCTAssertEqual(screen.calls.entries.count, 3)
    }

    func testProgressDismissDoesNotCancelSignal() throws {
        let screen = try Screen(initial: Self.progressRecord(isDark: false))
        XCTAssertTrue(screen.runtime.handle("dismiss"))
        XCTAssertEqual(screen.runtime.value(of: "dismissed"), .bool(true))
        XCTAssertEqual(screen.calls.entries, [
            Call("progressModal.state"),
            Call("ui.done", [.string("dismiss")]),
        ])
        XCTAssertTrue(screen.runtime.handle("cancel"))
        XCTAssertEqual(screen.calls.entries.count, 2)
    }

    func testSuccessIconOnlyAndWithCaptionAndLinks() throws {
        let iconOnly = try Screen(initial: Self.successRecord(isDark: false, textSpans: []))
        let box = try XCTUnwrap(iconOnly.element("success"))
        XCTAssertEqual(box.style.width, 80)
        XCTAssertEqual(box.style.height, 80)
        XCTAssertEqual(box.style.cornerRadius, 10)
        XCTAssertEqual(box.style.backdrop, .record(["material": .string("light"), "followsWindow": .bool(true)]))
        XCTAssertNil(iconOnly.element("successMaterial"))
        let icon = try XCTUnwrap(iconOnly.element("icon"))
        XCTAssertEqual(icon.style.image, "progressModal:icon")
        XCTAssertEqual(icon.style.width, 40)
        XCTAssertEqual(icon.style.height, 40)
        XCTAssertNil(iconOnly.element("text"))

        iconOnly.push(Self.successRecord(isDark: true, textSpans: []))
        XCTAssertEqual(iconOnly.element("success")?.style.backdrop, .record(["material": .string("dark"), "followsWindow": .bool(true)]))

        XCTAssertTrue(iconOnly.runtime.handle("cancel"))
        XCTAssertEqual(iconOnly.calls.entries, [
            Call("progressModal.state"),
            Call("ui.done", [.string("cancel")]),
        ])

        let captionSpans: [Value] = [
            .record(["text": .string("Saved to "), "size": .double(13), "weight": .string("regular"), "color": .string("#000000ff")]),
            .record(["text": .string("Downloads"), "size": .double(13), "weight": .string("medium"), "color": .string("#2481ccff"), "link": .string("link:0")]),
        ]
        let withText = try Screen(initial: Self.successRecord(isDark: true, width: 240, height: 60, textSpans: captionSpans, textMaxWidth: 140))
        let textBox = try XCTUnwrap(withText.element("success"))
        XCTAssertEqual(textBox.style.width, 240)
        XCTAssertEqual(textBox.style.height, 60)
        XCTAssertEqual(textBox.style.backdrop, .record(["material": .string("dark"), "followsWindow": .bool(true)]))
        XCTAssertEqual(textBox.style.cornerRadius, 10)
        XCTAssertNil(withText.element("successMaterial"))
        let text = try XCTUnwrap(withText.element("text"))
        XCTAssertEqual(text.style.spans, .list(captionSpans))
        XCTAssertEqual(text.style.maxWidth, 140)

        try withText.clickLink("link:0")
        XCTAssertEqual(withText.calls.entries, [
            Call("progressModal.state"),
            Call("progressModal.openLink", [.string("link:0")]),
        ])
        XCTAssertEqual(withText.runtime.value(of: "dismissed"), .bool(false))

        XCTAssertTrue(withText.runtime.handle("dismiss"))
        XCTAssertEqual(withText.calls.entries.last, Call("ui.done", [.string("dismiss")]))
    }

    func testTextModalLayoutTitleButtonThemeAndSingleFireCallbacks() throws {
        let spans: [Value] = [
            .record(["text": .string("Upgrade to "), "size": .double(13), "weight": .string("regular"), "color": .string("#000000ff")]),
            .record(["text": .string("Telegram Premium"), "size": .double(14), "weight": .string("regular"), "color": .string("#2481ccff"), "link": .string("premium")]),
        ]
        let screen = try Screen(initial: Self.textRecord(
            isDark: false,
            width: 320,
            height: 60,
            radius: 20,
            title: "Folder Limit",
            titleWeight: "medium",
            textSpans: spans,
            button: "Learn More",
            buttonWidth: 82,
            hasCallback: true
        ))

        let toast = try XCTUnwrap(screen.element("toast"))
        XCTAssertEqual(toast.style.width, 320)
        XCTAssertEqual(toast.style.height, 60)
        XCTAssertEqual(toast.style.cornerRadius, 20)
        XCTAssertEqual(screen.element("toastBody")?.style.tapOnPress, true)
        try assertToastChrome(toast, isDark: false, forceDark: false, radius: 20)

        let title = try XCTUnwrap(screen.element("title"))
        XCTAssertEqual(title.style.spans, .list([.record(["text": .string("Folder Limit"), "weight": .string("medium")])]))
        XCTAssertEqual(title.style.margin?.leading, 10)
        XCTAssertEqual(title.style.margin?.top, 10)

        let text = try XCTUnwrap(screen.element("text"))
        XCTAssertEqual(text.style.spans, .list(spans))
        XCTAssertEqual(text.style.margin?.top, 32)

        let button = try XCTUnwrap(screen.element("button"))
        XCTAssertEqual(button.style.tapOnPress, true)
        XCTAssertEqual(button.style.width, 82)
        XCTAssertEqual(button.style.height, 16)
        XCTAssertEqual(button.style.pressScale, 1.03)

        try screen.tap("button")
        try screen.tap("toastBody")
        XCTAssertEqual(screen.calls.entries, [
            Call("progressModal.state"),
            Call("progressModal.invoke", [.string("action")]),
            Call("ui.done", [.string("dismiss")]),
        ])
    }

    func testTextModalLinkTapBodyTapAndNoCallbackBodyTap() throws {
        let spans: [Value] = [
            .record(["text": .string("Open "), "size": .double(13), "weight": .string("regular"), "color": .string("#ffffffff")]),
            .record(["text": .string("Settings"), "size": .double(14), "weight": .string("regular"), "color": .string("#20eedaff"), "link": .string("settings")]),
        ]
        let linked = try Screen(initial: Self.textRecord(
            isDark: true,
            width: 220,
            height: 36,
            radius: 18,
            title: nil,
            titleWeight: "bold",
            textSpans: spans,
            button: nil,
            buttonWidth: 0,
            hasCallback: true,
            forceDark: true
        ))
        XCTAssertNil(linked.element("title"))
        XCTAssertNil(linked.element("button"))
        XCTAssertEqual(linked.element("toast")?.style.cornerRadius, 18)
        try assertToastChrome(try XCTUnwrap(linked.element("toast")), isDark: true, forceDark: true, radius: 18)

        try linked.clickLink("settings")
        XCTAssertEqual(linked.runtime.value(of: "dismissed"), .bool(false))
        try linked.tap("toastBody")
        XCTAssertEqual(linked.calls.entries, [
            Call("progressModal.state"),
            Call("progressModal.invoke", [.string("settings")]),
            Call("progressModal.invoke", [.string("")]),
            Call("ui.done", [.string("dismiss")]),
        ])

        let bodyTap = try Screen(initial: Self.textRecord(
            isDark: false,
            width: 200,
            height: 36,
            radius: 18,
            title: nil,
            titleWeight: "medium",
            textSpans: spans,
            button: nil,
            buttonWidth: 0,
            hasCallback: true
        ))
        try bodyTap.tap("toastBody")
        XCTAssertEqual(bodyTap.calls.entries, [
            Call("progressModal.state"),
            Call("progressModal.invoke", [.string("")]),
            Call("ui.done", [.string("dismiss")]),
        ])

        let passive = try Screen(initial: Self.textRecord(
            isDark: true,
            width: 240,
            height: 55,
            radius: 20,
            title: "Offer Submitted",
            titleWeight: "bold",
            textSpans: spans,
            button: nil,
            buttonWidth: 0,
            hasCallback: false
        ))
        XCTAssertEqual(passive.element("title")?.style.spans, .list([.record(["text": .string("Offer Submitted"), "weight": .string("bold")])]))
        try passive.tap("toastBody")
        XCTAssertEqual(passive.calls.entries, [
            Call("progressModal.state"),
            Call("ui.done", [.string("dismiss")]),
        ])
    }

    func testTextModalDrawsGlassBorderAndShadow() throws {
        let light = try Screen(initial: Self.textRecord(
            isDark: false, width: 200, height: 36, radius: 18, title: nil, titleWeight: "medium",
            textSpans: [], button: nil, buttonWidth: 0, hasCallback: false
        ))
        let lightToast = try XCTUnwrap(light.element("toast"))
        try assertToastChrome(lightToast, isDark: false, forceDark: false, radius: 18)
        XCTAssertEqual(lightToast.style.borderWidth, 0.5)

        let dark = try Screen(initial: Self.textRecord(
            isDark: true, width: 200, height: 36, radius: 18, title: nil, titleWeight: "bold",
            textSpans: [], button: nil, buttonWidth: 0, hasCallback: false, forceDark: true
        ))
        let darkToast = try XCTUnwrap(dark.element("toast"))
        try assertToastChrome(darkToast, isDark: true, forceDark: true, radius: 18)
        XCTAssertEqual(darkToast.style.borderWidth, 0)

        light.push(Self.textRecord(
            isDark: true, width: 200, height: 36, radius: 18, title: nil, titleWeight: "bold",
            textSpans: [], button: nil, buttonWidth: 0, hasCallback: false
        ))
        let switched = try XCTUnwrap(light.element("toast"))
        XCTAssertEqual(switched.style.borderWidth, 0)
    }

    private func assertToastChrome(_ toast: Element, isDark: Bool, forceDark: Bool, radius: Double) throws {
        guard case let .record(glass) = toast.style.backdrop else {
            return XCTFail("toast draws glass")
        }
        XCTAssertEqual(glass["material"], .string("glass"))
        XCTAssertEqual(glass["radius"]?.asDouble, radius)
        XCTAssertEqual(glass["tint"], .string("#ffffffff"))
        XCTAssertEqual(glass["tintAlpha"]?.asDouble, 0.9)
        XCTAssertEqual(glass["appearance"]?.text ?? "", forceDark ? "dark" : "")
        XCTAssertEqual(glass["shadow"]?.isTruthy, false)
        XCTAssertEqual(glass["border"]?.isTruthy, false)
        guard case let .record(shadow) = toast.style.shadowStyle else {
            return XCTFail("toast draws a shadow")
        }
        XCTAssertEqual(shadow["color"], .string("#000000ff"))
        XCTAssertEqual(shadow["radius"]?.asDouble, 8)
        XCTAssertEqual(shadow["x"]?.asDouble, 0)
        XCTAssertEqual(shadow["y"]?.asDouble, -2)
        XCTAssertEqual(shadow["opacity"]?.asDouble, isDark ? 0 : 0.12)
        XCTAssertEqual(toast.style.borderWidth, isDark ? 0 : 0.5)
    }

    private static func progressRecord(isDark: Bool) -> Value {
        baseRecord(mode: "progress", isDark: isDark, width: 80, height: 80, radius: 20)
    }

    private static func successRecord(isDark: Bool, width: Double = 80, height: Double = 80, textSpans: [Value], textMaxWidth: Double = 0) -> Value {
        baseRecord(
            mode: "success",
            isDark: isDark,
            width: width,
            height: height,
            radius: 10,
            icon: "progressModal:icon",
            iconWidth: 40,
            iconHeight: 40,
            textSpans: textSpans,
            textMaxWidth: textMaxWidth
        )
    }

    private static func textRecord(
        isDark: Bool,
        width: Double,
        height: Double,
        radius: Double,
        title: String?,
        titleWeight: String,
        textSpans: [Value],
        button: String?,
        buttonWidth: Double,
        hasCallback: Bool,
        forceDark: Bool = false
    ) -> Value {
        baseRecord(
            mode: "text",
            isDark: isDark,
            forceDark: forceDark,
            width: width,
            height: height,
            radius: radius,
            titleSpans: title.map { [.record(["text": .string($0), "weight": .string(titleWeight)])] } ?? [],
            textSpans: textSpans,
            textOriginY: title == nil ? 10 : 32,
            buttonSpans: button.map { [.record(["text": .string($0)])] } ?? [],
            buttonWidth: buttonWidth,
            buttonHeight: buttonWidth > 0 ? 16 : 0,
            hasCallback: hasCallback
        )
    }

    private static func baseRecord(
        mode: String,
        isDark: Bool,
        forceDark: Bool = false,
        width: Double,
        height: Double,
        radius: Double,
        icon: String = "",
        iconWidth: Double = 0,
        iconHeight: Double = 0,
        titleSpans: [Value] = [],
        textSpans: [Value] = [],
        textMaxWidth: Double = 400,
        textOriginY: Double = 10,
        buttonSpans: [Value] = [],
        buttonWidth: Double = 0,
        buttonHeight: Double = 0,
        hasCallback: Bool = false
    ) -> Value {
        .record([
            "mode": .string(mode),
            "isDark": .bool(isDark),
            "forceDark": .bool(forceDark),
            "tint": .string("#ffffffff"),
            "rim": .string("#0000001f"),
            "shadowColor": .string("#000000ff"),
            "hairline": .double(0.5),
            "width": .double(width),
            "height": .double(height),
            "radius": .double(radius),
            "icon": .string(icon),
            "iconWidth": .double(iconWidth),
            "iconHeight": .double(iconHeight),
            "titleSpans": .list(titleSpans),
            "textSpans": .list(textSpans),
            "textMaxWidth": .double(textMaxWidth),
            "textOriginY": .double(textOriginY),
            "buttonSpans": .list(buttonSpans),
            "buttonWidth": .double(buttonWidth),
            "buttonHeight": .double(buttonHeight),
            "hasCallback": .bool(hasCallback),
        ])
    }

    private struct Call: Equatable {
        let function: String
        let arguments: [Value]

        init(_ function: String, _ arguments: [Value] = []) {
            self.function = function
            self.arguments = arguments
        }
    }

    private final class Calls {
        var entries: [Call] = []
    }

    private final class Screen {
        let document: Document
        let runtime: LoomRuntime
        let calls = Calls()
        private var pushUpdate: ((Value) -> Void)?

        init(initial: Value) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("AlertsUI/Sources/AlertsUI/Loom/alerts.progress_modal.loomb")
            let calls = self.calls
            let libraries = LoomTelegramLibraries.registry()
            var sink: ((Value) -> Void)?
            libraries.implementSource("progressModal.state") { args, _, update in
                calls.entries.append(Call("progressModal.state", args))
                sink = update
                update(initial)
                return {}
            }
            for name in ["progressModal.cancel", "progressModal.invoke", "progressModal.openLink", "ui.done"] {
                libraries.implementAction(name) { args, _ in
                    calls.entries.append(Call(name, args))
                }
            }
            document = try Document(data: try LoomScreenBuild.binary(at: file, profile: .telegram))
            runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            self.pushUpdate = sink
        }

        func push(_ value: Value) {
            pushUpdate?(value)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let target = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
            _ = runtime.flush()
        }

        func clickLink(_ link: String) throws {
            let target = try XCTUnwrap(element("text"))
            runtime.perform(action: try XCTUnwrap(target.style.onLink), on: target, arguments: [.string(link)])
            _ = runtime.flush()
        }
    }
}
