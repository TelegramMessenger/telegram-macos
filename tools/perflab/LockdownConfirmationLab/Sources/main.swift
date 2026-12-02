import AppKit
import QuartzCore
import AlertsUI
import ColorPalette
import InAppSettings
import Localization
import TelegramMedia
import TelegramTheme
import TGUIKit
import TLottie

extension TLottieBridge: @retroactive LottieRendererBridge {}

private func makeTheme(dark: Bool) -> TelegramPresentationTheme {
    return generateTheme(
        palette: dark ? nightAccentPalette : dayClassicPalette,
        cloudTheme: nil,
        bubbled: false,
        fontSize: 13,
        wallpaper: .init()
    )
}

private func initializePresentation() {
    precondition(Thread.isMainThread)
    makeLottieRenderer = { TLottieBridge(json: $0) }
    setEnglishCatalogCopyDirectory(Bundle.module.resourceURL)
    let placeholder = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
        NSColor.black.setFill()
        rect.insetBy(dx: 4, dy: 4).fill()
        return true
    }
    for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
        let image = placeholder.copy() as! NSImage
        image.setName(name)
    }
    TelegramThemeHooks.install(TelegramThemeHooks(
        image: { _ in placeholder },
        icons: { generateIcons(from: $0, bubbled: $1) },
        chatGroupToggleSelected: { color, _ in placeholder.precomposed(color) },
        chatGroupToggleUnselected: { color, _ in placeholder.precomposed(color) },
        setDefaultTheme: { setDefaultTheme(for: $0) },
        liteMode: { LiteMode.standart },
        darkAppearance: { makeTheme(dark: true) },
        liveStreamBadgeColor: { .systemRed }
    ))
    System.updateScaleFactor(NSScreen.main?.backingScaleFactor ?? 2)
    _ = theme
    precondition(L.alert.cancel == "Cancel", "English localization was not loaded")
}

private final class ModalStage: View {
    var didRemoveModal: (() -> Void)?

    override func willRemoveSubview(_ subview: NSView) {
        super.willRemoveSubview(subview)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.subviews.isEmpty else { return }
            self.didRemoveModal?()
        }
    }
}

private final class Lab: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private enum PresentationState {
        case idle
        case presented
        case dismissing(reopen: Bool)
    }

    private let window: Window
    private let stage: ModalStage
    private let strip: View
    private let showButton = NSButton(title: "Show", target: nil, action: nil)
    private let themeSwitch = NSSegmentedControl(labels: ["Light", "Dark"], trackingMode: .selectOne, target: nil, action: nil)
    private let slowToggle = NSButton(checkboxWithTitle: "Slow CA (5×)", target: nil, action: nil)
    private let resultLabel = NSTextField(labelWithString: "")
    private var state = PresentationState.idle
    private let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    override init() {
        let bounds = NSRect(x: 0, y: 0, width: 760, height: 660)
        window = Window(contentRect: bounds, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        stage = ModalStage(frame: NSRect(x: 0, y: 66, width: bounds.width, height: bounds.height - 66))
        strip = View(frame: NSRect(x: 0, y: 0, width: bounds.width, height: 66))
        super.init()

        window.title = "Lockdown Confirmation Lab"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 640, height: 560)
        window.delegate = self
        let content = View(frame: bounds)
        window.contentView = content
        stage.autoresizingMask = [.width, .height]
        strip.autoresizingMask = [.width]
        content.addSubview(stage)
        content.addSubview(strip)

        showButton.bezelStyle = .rounded
        showButton.frame = NSRect(x: 14, y: 17, width: 72, height: 32)
        showButton.target = self
        showButton.action = #selector(showConfirmation)
        strip.addSubview(showButton)

        themeSwitch.frame = NSRect(x: 100, y: 20, width: 120, height: 26)
        themeSwitch.selectedSegment = 0
        themeSwitch.target = self
        themeSwitch.action = #selector(changeTheme)
        themeSwitch.toolTip = "Reopens the confirmation using the selected theme."
        strip.addSubview(themeSwitch)

        slowToggle.frame = NSRect(x: 236, y: 20, width: 132, height: 26)
        slowToggle.target = self
        slowToggle.action = #selector(changeSpeed)
        slowToggle.toolTip = "Slows Core Animation to 20%. Display-link slider springs and Lottie retain their production timing."
        strip.addSubview(slowToggle)

        resultLabel.frame = NSRect(x: 384, y: 17, width: bounds.width - 400, height: 34)
        resultLabel.autoresizingMask = [.width]
        resultLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        resultLabel.maximumNumberOfLines = 2
        strip.addSubview(resultLabel)

        modalParentViewRedirect = { [weak self] candidate in
            guard let self, candidate === self.window else { return nil }
            return self.stage
        }
        stage.didRemoveModal = { [weak self] in
            self?.modalDidDisappear()
        }
        applyTheme()
        log("Ready")
        window.center()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in
            self?.showConfirmation()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func windowWillClose(_ notification: Notification) {
        stage.didRemoveModal = nil
        modalParentViewRedirect = nil
        closeAllModals(window: window)
    }

    @objc private func showConfirmation() {
        guard case .idle = state else { return }
        state = .presented
        showButton.isEnabled = false
        log("Presented")
        confirmLockdownAction(
            for: window,
            title: "Turn Off Lockdown Mode?",
            information: "Media, links, files and the AI agent go back to your normal settings. Privacy settings you changed stay as they are. Rare image formats come back the next time you open Telegram.",
            action: "Turn Off"
        ) { [weak self] confirmed in
            guard let self else { return }
            if case .presented = self.state {
                self.state = .dismissing(reopen: false)
            }
            self.log(confirmed ? "Confirmed" : "Cancelled")
        }
    }

    private func modalDidDisappear() {
        let reopen: Bool
        if case let .dismissing(shouldReopen) = state {
            reopen = shouldReopen
        } else {
            reopen = false
        }
        state = .idle
        showButton.isEnabled = true
        if reopen {
            showConfirmation()
        }
    }

    @objc private func changeTheme() {
        applyTheme()
        switch state {
        case .idle:
            break
        case .presented:
            state = .dismissing(reopen: true)
            closeAllModals(window: window)
        case .dismissing:
            state = .dismissing(reopen: true)
        }
    }

    private func applyTheme() {
        let selected = makeTheme(dark: themeSwitch.selectedSegment == 1)
        telegramUpdateTheme(selected, window: window, animated: false)
        stage.backgroundColor = selected.colors.grayBackground
        strip.backgroundColor = selected.colors.background
        resultLabel.textColor = selected.colors.grayText
    }

    @objc private func changeSpeed() {
        guard let layer = stage.layer else { return }
        let now = CACurrentMediaTime()
        let localTime = layer.convertTime(now, from: nil)
        let parentTime = layer.superlayer?.convertTime(now, from: nil) ?? now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.speed = slowToggle.state == .on ? 0.2 : 1
        layer.timeOffset = localTime
        layer.beginTime = parentTime
        CATransaction.commit()
    }

    private func log(_ message: String) {
        let time = timestamp.string(from: Date())
        resultLabel.stringValue = "\(message)\n\(time)"
        print("[\(time)] \(message)")
        fflush(stdout)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
initializePresentation()
let menu = NSMenu()
let applicationItem = NSMenuItem()
let applicationMenu = NSMenu()
applicationMenu.addItem(withTitle: "Quit Lockdown Confirmation Lab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
applicationItem.submenu = applicationMenu
menu.addItem(applicationItem)
app.mainMenu = menu
private let lab = Lab()
app.delegate = lab
app.run()
