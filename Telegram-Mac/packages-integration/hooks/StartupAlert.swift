import AppKit
import ColorPalette
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import TelegramTheme
import ThemeSettings

private final class StartupAlertWindow: NSWindow {
    var onReturn: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, (event.keyCode == 36 || event.keyCode == 76) { onReturn?(); return true }
        return super.performKeyEquivalent(with: event)
    }
}

@discardableResult
func runStartupAlert(title: String, info: String, buttons: [String], usesAppTheme: Bool = false, activates: Bool = true) -> Int {
    assert(Thread.isMainThread)
    let titles = Array(buttons.prefix(3))
    guard !titles.isEmpty else { assertionFailure("startup alert could not be presented"); return -1 }
    let pres = usesAppTheme ? theme : generateTheme(palette: Platform.current.application.effectiveAppearance == .dark ? darkPalette : dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13.0, wallpaper: ThemeWallpaper())
    guard let env = InputDataUIHooks.shared.loomEnvironment(pres) else { assertionFailure("startup alert could not be presented"); return -1 }
    let colors = pres.colors, width: CGFloat = 350
    let state: [String: Value] = ["m": .record(["title": .string(title), "info": .string(info), "infoColor": .string(colors.darkGrayText.loomSRGBHex(uppercase: false)), "buttons": .list(titles.map(Value.string))])]
    guard let screen = LoomEmbeddedScreen(.bundled(id: "alerts.startup", bundle: AlertsLoomScreens.loomBundle), environment: env, account: nil, frame: NSRect(x: 0, y: 0, width: width, height: 1000), state: state, automaticallyUpdatesAppearance: false) else { return -1 }
    let visH = Platform.current.screens.main?.visibleFrame.height ?? 800
    let height = min(max(screen.view.firstScroll()?.contentSize.height ?? 0, 120), max(visH - 80, 120))
    let window = StartupAlertWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    window.title = title; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false; window.isExcludedFromWindowsMenu = true; window.hidesOnDeactivate = false; window.appearance = colors.appearance.nsAppearance; window.backgroundColor = colors.background.nsColor
    for k in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(k)?.isHidden = true }
    window.contentView = screen.view; screen.view.frame = NSRect(x: 0, y: 0, width: width, height: height); screen.view.updateNow()
    var finished = false
    func finish(_ idx: Int) { guard !finished, idx >= 0, idx < titles.count else { return }; finished = true; Platform.current.application.stopModal(code: idx) }
    screen.onEvent = { name, args in if name == "press", let i = args.first?.asInt { finish(i) } }
    window.onReturn = { finish(0) }
    if activates { Platform.current.application.activate(ignoringOtherApps: true) }
    window.center()
    let resp = Platform.current.application.runModal(for: window)
    screen.onEvent = nil; window.onReturn = nil; window.close(); window.contentView = nil
    return resp >= 0 ? resp : -1
}
