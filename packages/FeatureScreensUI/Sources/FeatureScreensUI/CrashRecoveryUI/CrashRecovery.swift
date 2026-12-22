import Cocoa
import LoomAppKit; import FoundationUtils; import TelegramTheme
import SwiftSignalKit
import ColorPalette
import Strings
import AppAnalytics
import LockdownDialogs

public enum CrashRecoveryUpdateState: Equatable {
    case checking
    case downloading(version: String, current: Int, total: Int)
    case preparing(version: String)
    case readyToInstall(version: String)
    case installing, upToDate, failed
}

public struct CrashRecoveryUpdater {
    public let state: Signal<CrashRecoveryUpdateState, NoError>, check: () -> Void, install: () -> Void
    public init(state: Signal<CrashRecoveryUpdateState, NoError>, check: @escaping () -> Void, install: @escaping () -> Void) {
        (self.state, self.check, self.install) = (state, check, install)
    }
}

public enum CrashRecoveryUpdate {
    case updater(CrashRecoveryUpdater)
    case appStore, website
}

public enum CrashRecoveryResult { case continueLaunch, resetLocalData }

public func runCrashRecovery(update: CrashRecoveryUpdate) -> CrashRecoveryResult {
    let previousTheme = presentation, palette = systemPalette()
    updateTheme(PresentationTheme(colors: palette, search: previousTheme.search, inputTheme: previousTheme.inputTheme))
    defer { updateTheme(previousTheme) }
    guard let controller = CrashRecoveryWindowController(update: update, palette: palette) else {
        assertionFailure("recovery.window.loomb is missing from the FeatureScreensUI bundle")
        return runFallbackRecovery()
    }
    return controller.run()
}

private func runFallbackRecovery() -> CrashRecoveryResult {
    let alert = NSAlert()
    alert.alertStyle = .critical
    alert.messageText = L.crashRecovery.resetTitle
    alert.informativeText = L.crashRecovery.resetInfo
    alert.addButton(withTitle: L.crashRecovery.continueAnyway)
    let reset = alert.addButton(withTitle: L.crashRecovery.resetConfirm)
    if #available(macOS 11.0, *) { reset.hasDestructiveAction = true }
    Platform.current.application.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn ? .resetLocalData : .continueLaunch
}

private func systemPalette() -> ColorPalette {
    if #available(macOS 10.14, *), Platform.current.application.effectiveAppearance == .dark { return darkPalette }
    return whitePalette
}

private let appStoreURL = URL(string: "macappstore://apps.apple.com/app/id747648890")!
private let websiteURL = URL(string: "https://macos.telegram.org")!

private final class CrashRecoveryWindowController: NSObject, NSWindowDelegate {
    private let update: CrashRecoveryUpdate, window: Window, view: CrashRecoveryView
    private let disposable = MetaDisposable()
    private var state: CrashRecoveryUpdateState = .checking
    private var pendingState: CrashRecoveryUpdateState?
    private var openedExternal = false, confirmingReset = false
    private let resetConfirmationOwner = NSObject()
    private var result: CrashRecoveryResult = .continueLaunch
    init?(update: CrashRecoveryUpdate, palette: ColorPalette) {
        guard let view = CrashRecoveryView(palette: palette) else { return nil }
        (self.update, self.view) = (update, view)
        self.window = Window(contentRect: NSMakeRect(0, 0, CrashRecoveryView.width, 400), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.title = L.crashRecovery.title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        if #available(macOS 10.14, *) { window.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua) }
        window.backgroundColor = palette.background.nsColor
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self
        window.contentView = view.loomView
    }

    func run() -> CrashRecoveryResult {
        view.loomView.onEmit = { [weak self] event, _ in
            guard let self else { return }
            switch event {
            case "install": if case let .updater(updater) = self.update { updater.install() }
            case "check": if case let .updater(updater) = self.update { updater.check() }
            case "quit": Platform.current.application.terminate()
            case "external":
                self.openExternal(self.externalURL) { [weak self] in
                    guard let self, !self.openedExternal else { return }
                    self.openedExternal = true
                    self.render(animated: true)
                }
            case "secondary": self.finish(.continueLaunch)
            case "website": self.openExternal(websiteURL)
            case "reset": self.confirmReset()
            case "confirmCancel": self.cancelResetConfirmation()
            case "confirmReset": self.resetLocalData()
            default: break
            }
        }
        render(animated: false)
        if case let .updater(updater) = update {
            disposable.set(updater.state.start(next: { [weak self] state in
                CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { self?.enqueue(state) }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }))
            updater.check()
        }
        window.set(handler: { [weak self] _ in
            guard let self else { return .invoked }
            if self.confirmingReset { self.cancelResetConfirmation() } else if !self.openedExternal { self.view.loomView.runtime.handle("performPrimary", []) }
            return .invoked
        }, with: self, for: .Return, priority: .high)
        window.set(handler: { [weak self] _ in
            self?.dismiss()
            return .invoked
        }, with: self, for: .Escape, priority: .high)
        window.setContentSize(NSMakeSize(CrashRecoveryView.width, view.requiredHeight))
        window.center()
        Platform.current.application.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let quitMonitor = Platform.current.input.monitorLocal(matching: .keyDown) { event in
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "q" {
                Platform.current.application.terminate()
                return nil
            }
            return event
        }
        Analytics.shared.screens.showStandalone(.appCrashRecovery, owner: self)
        Platform.current.application.runModal(for: window)
        Analytics.shared.screens.hideStandalone(owner: self)
        if confirmingReset { Analytics.shared.screens.hideStandalone(owner: resetConfirmationOwner) }
        if let quitMonitor { quitMonitor.cancel() }
        disposable.dispose()
        window.removeAllHandlers(for: self)
        window.orderOut(nil)
        return result
    }

    private func enqueue(_ state: CrashRecoveryUpdateState) {
        let scheduled = pendingState != nil
        pendingState = state
        guard !scheduled else { return }
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, let pendingState = self.pendingState else { return }
            self.pendingState = nil
            guard self.state != pendingState else { return }
            self.state = pendingState
            self.render(animated: true)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    private func render(animated: Bool) { view.update(update: update, state: state, openedExternal: openedExternal, animated: animated) }
    private var externalURL: URL {
        if case .appStore = update { return appStoreURL }
        return websiteURL
    }
    private func openExternal(_ url: URL, completion: @escaping () -> Void = {}) {
        confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
            if confirmed {
                Platform.current.workspace.open(url)
                completion()
            }
        }
    }

    private func confirmReset() {
        guard !confirmingReset else { return }
        confirmingReset = true
        Analytics.shared.screens.showStandalone(.appCrashRecoveryResetConfirmation, owner: resetConfirmationOwner)
        view.setConfirming(true, animated: true)
    }

    private func cancelResetConfirmation() {
        guard confirmingReset else { return }
        confirmingReset = false
        Analytics.shared.screens.hideStandalone(owner: resetConfirmationOwner)
        view.setConfirming(false, animated: true)
    }

    private func resetLocalData() {
        guard confirmingReset else { return }
        confirmingReset = false
        Analytics.shared.screens.hideStandalone(owner: resetConfirmationOwner)
        finish(.resetLocalData)
    }
    private func finish(_ result: CrashRecoveryResult) {
        self.result = result
        Platform.current.application.stopModal(code: nil)
    }
    private func dismiss() { if confirmingReset { cancelResetConfirmation() } else { finish(.continueLaunch) } }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismiss()
        return false
    }
}
