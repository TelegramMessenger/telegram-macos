import Foundation; import PlatformServices
import LoomSignalBridge
import LoomUI
import InputDataUI; import FoundationUtils; import TelegramTheme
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
        return Hosts.current.confirmCritical(L.crashRecovery.resetTitle, L.crashRecovery.resetInfo, keep: L.crashRecovery.continueAnyway, destroy: L.crashRecovery.resetConfirm) ? .resetLocalData : .continueLaunch
    }
    return controller.run()
}

private func systemPalette() -> ColorPalette {
    if #available(macOS 10.14, *), Platform.current.application.effectiveAppearance == .dark { return darkPalette }
    return whitePalette
}

private let appStoreURL = URL(string: "macappstore://apps.apple.com/app/id747648890")!
#if os(macOS)
private let websiteURL = URL(string: "https://macos.telegram.org")!
#else
private let websiteURL = URL(string: "https://desktop.telegram.org/")!
#endif

public final class CrashRecoveryWindowController {
    private var completion: ((CrashRecoveryResult) -> Void)?
    public var content: LoomView { view.loomView }

    public convenience init?(in window: DialogWindow, completion: @escaping (CrashRecoveryResult) -> Void) {
        self.init(update: .website, palette: presentation.colors, host: window)
        self.completion = completion
    }

    private let update: CrashRecoveryUpdate, window: DialogWindow, view: CrashRecoveryView
    private let disposable = MetaDisposable()
    private var state: CrashRecoveryUpdateState = .checking
    private var pendingState: CrashRecoveryUpdateState?
    private var openedExternal = false, confirmingReset = false
    private var result: CrashRecoveryResult = .continueLaunch
    init?(update: CrashRecoveryUpdate, palette: ColorPalette, host: DialogWindow? = nil) {
        guard let view = CrashRecoveryView(palette: palette) else { return nil }
        (self.update, self.view) = (update, view)
        window = host ?? Hosts.current.dialogWindow(view.loomView, title: L.crashRecovery.title, background: palette.background, isDark: palette.isDark)
        window.closeInterceptor = { [weak self] in self?.dismiss(); return true }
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
            case "reset": self.setConfirmingReset(true)
            case "confirmCancel": self.setConfirmingReset(false)
            case "confirmReset" where self.confirmingReset: self.finish(.resetLocalData)
            default: break
            }
        }
        render(animated: false)
        if case let .updater(updater) = update {
            disposable.set(updater.state.start(next: { [weak self] state in
                RunLoop.main.perform(inModes: [.common]) { self?.enqueue(state) }
            }))
            updater.check()
        }
        window.set(.Return, nil, with: self, priority: .high) { [weak self] _ in
            guard let self else { return .invoked }
            if self.confirmingReset { self.setConfirmingReset(false) } else if !self.openedExternal { self.view.loomView.runtime.handle("performPrimary", []) }
            return .invoked
        }
        window.set(.Escape, nil, with: self, priority: .high) { [weak self] _ in
            self?.dismiss()
            return .invoked
        }
        Analytics.shared.screens.showStandalone(.appCrashRecovery, owner: self)
    }

    func run() -> CrashRecoveryResult {
        window.presentDialog(size: CGSize(width: CrashRecoveryView.width, height: view.requiredHeight))
        let quitMonitor = Platform.current.input.monitorLocal([.keyDown]) { event in
            if event.modifiers == .command, event.charactersIgnoringModifiers == "q" {
                Platform.current.application.terminate()
                return nil
            }
            return event
        }
        Platform.current.application.runModal(for: window)
        quitMonitor?.cancel()
        close()
        window.orderOut(nil)
        return result
    }

    private func close() {
        window.closeInterceptor = nil
        Analytics.shared.screens.hideStandalone(owner: self)
        if confirmingReset { Analytics.shared.screens.hideStandalone(owner: window) }
        confirmingReset = false
        disposable.dispose()
        window.removeAllHandlers(for: self)
    }

    private func enqueue(_ state: CrashRecoveryUpdateState) {
        let scheduled = pendingState != nil
        pendingState = state
        guard !scheduled else { return }
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            guard let self, let pendingState = self.pendingState else { return }
            self.pendingState = nil
            guard self.state != pendingState else { return }
            self.state = pendingState
            self.render(animated: true)
        }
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

    private func setConfirmingReset(_ value: Bool) {
        guard confirmingReset != value else { return }
        confirmingReset = value
        if value { Analytics.shared.screens.showStandalone(.appCrashRecoveryResetConfirmation, owner: window) }
        else { Analytics.shared.screens.hideStandalone(owner: window) }
        view.setConfirming(value, animated: true)
    }

    private func finish(_ result: CrashRecoveryResult) {
        if let completion {
            self.completion = nil
            close()
            content.onEmit = nil
            content.removeFromSuperview()
            completion(result)
        } else {
            self.result = result
            Platform.current.application.stopModal(code: nil)
        }
    }
    private func dismiss() { if confirmingReset { setConfirmingReset(false) } else { finish(.continueLaunch) } }
}
