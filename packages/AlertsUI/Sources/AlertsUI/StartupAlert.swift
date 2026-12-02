import Cocoa
import ColorPalette
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import ThemeSettings

public let startupAlertAborted = -1

@discardableResult
public func runStartupAlert(title: String, info: String, buttons: [String], usesAppTheme: Bool = false, activates: Bool = true) -> Int {
    assert(Thread.isMainThread)
    let titles = Array(buttons.prefix(3))
    guard !titles.isEmpty, let session = StartupAlertSession(title: title, info: info, buttons: titles, usesAppTheme: usesAppTheme) else {
        assertionFailure("startup alert could not be presented")
        return startupAlertAborted
    }
    return session.run(activates: activates)
}

private enum StartupAlertTheme {
    static var isDark: Bool {
        if #available(macOS 10.14, *) {
            return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        return false
    }

    static func system() -> TelegramPresentationTheme {
        generateTheme(palette: isDark ? darkPalette : dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13.0, wallpaper: ThemeWallpaper())
    }
}

private final class StartupAlertWindow: NSWindow {
    var onReturn: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            return super.performKeyEquivalent(with: event)
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class StartupAlertSession {
    private static let width: CGFloat = 350

    private let window: StartupAlertWindow
    private let screen: LoomEmbeddedScreen
    private let buttonCount: Int
    private var finished = false

    init?(title: String, info: String, buttons: [String], usesAppTheme: Bool) {
        let presentation = usesAppTheme ? theme : StartupAlertTheme.system()
        guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
        let colors = presentation.colors
        let buttonRecords: [Value] = buttons.enumerated().map { index, text in
            .record([
                "title": .string(text),
                "primary": .bool(index == 0),
                "tint": .string(index == 0 ? "accent" : ""),
            ])
        }
        let state: [String: Value] = [
            "m": .record([
                "title": .string(title),
                "info": .string(info),
                "infoColor": .string(ModalAlertLoomLibrary.hex(colors.darkGrayText)),
                "secondaryColor": .string(ModalAlertLoomLibrary.hex(colors.darkGrayText)),
                "buttons": .list(buttonRecords),
            ]),
        ]
        let measuringFrame = NSRect(x: 0, y: 0, width: Self.width, height: 1000)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "alerts.startup", bundle: .module), environment: environment, account: nil, frame: measuringFrame, state: state, automaticallyUpdatesAppearance: false) else { return nil }
        self.screen = screen
        self.buttonCount = buttons.count

        let visibleHeight = NSScreen.main?.visibleFrame.height ?? 800
        let contentHeight = screen.view.firstScroll()?.contentSize.height ?? 0
        let height = min(max(contentHeight, 120), max(visibleHeight - 80, 120))

        let window = StartupAlertWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: height), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.hidesOnDeactivate = false
        window.appearance = colors.appearance
        window.backgroundColor = colors.background
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }
        window.contentView = screen.view
        screen.view.frame = NSRect(x: 0, y: 0, width: Self.width, height: height)
        screen.view.updateNow()
        self.window = window

        screen.onEvent = { [weak self] name, arguments in
            guard name == "press", let index = arguments.first?.asInt else { return }
            self?.finish(index)
        }
        window.onReturn = { [weak self] in
            self?.finish(0)
        }
    }

    private func finish(_ index: Int) {
        guard !finished, index >= 0, index < buttonCount else { return }
        finished = true
        NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: index))
    }

    func run(activates: Bool) -> Int {
        if activates {
            NSApp.activate(ignoringOtherApps: true)
        }
        window.center()
        let response = NSApp.runModal(for: window)
        screen.onEvent = nil
        window.onReturn = nil
        window.close()
        window.contentView = nil
        return response.rawValue >= 0 ? response.rawValue : startupAlertAborted
    }
}
