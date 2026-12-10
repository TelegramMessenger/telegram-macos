import Cocoa
import LoomNative
import SwiftSignalKit
import ColorPalette
import KeyboardKey
import Localization
import AppAnalytics
import BasicAlerts
import LockdownDialogs

public enum CrashRecoveryUpdateState: Equatable {
    case checking
    case downloading(version: String, current: Int, total: Int)
    case preparing(version: String)
    case readyToInstall(version: String)
    case installing
    case upToDate
    case failed
}

public struct CrashRecoveryUpdater {
    public let state: Signal<CrashRecoveryUpdateState, NoError>
    public let check: () -> Void
    public let install: () -> Void

    public init(state: Signal<CrashRecoveryUpdateState, NoError>, check: @escaping () -> Void, install: @escaping () -> Void) {
        self.state = state
        self.check = check
        self.install = install
    }
}

public enum CrashRecoveryUpdate {
    case updater(CrashRecoveryUpdater)
    case appStore
    case website
}

public enum CrashRecoveryResult {
    case continueLaunch
    case resetLocalData
}

public func runCrashRecovery(update: CrashRecoveryUpdate) -> CrashRecoveryResult {
    let previousTheme = presentation
    let palette = systemPalette()
    updateTheme(PresentationTheme(colors: palette, search: previousTheme.search, inputTheme: previousTheme.inputTheme))
    defer {
        updateTheme(previousTheme)
    }
    guard let controller = CrashRecoveryWindowController(update: update, palette: palette) else {
        assertionFailure("recovery.window.loomb is missing from the CrashRecoveryUI bundle")
        return runFallbackRecovery()
    }
    return controller.run()
}

private func runFallbackRecovery() -> CrashRecoveryResult {
    let alert = NSAlert()
    alert.alertStyle = .critical
    alert.messageText = Text.resetTitle
    alert.informativeText = Text.resetText
    alert.addButton(withTitle: Text.continueAnyway)
    let reset = alert.addButton(withTitle: Text.resetConfirm)
    if #available(macOS 11.0, *) {
        reset.hasDestructiveAction = true
    }
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn ? .resetLocalData : .continueLaunch
}

private func systemPalette() -> ColorPalette {
    if #available(macOS 10.14, *), NSApp.effectiveAppearance.glassAppearance == .forceDark {
        return darkPalette
    }
    return whitePalette
}

private let appStoreURL = URL(string: "macappstore://apps.apple.com/app/id747648890")!
private let websiteURL = URL(string: "https://macos.telegram.org")!

private enum Text {
    static let title = L.crashRecovery.title
    static let message = L.crashRecovery.description
    static let checking = L.crashRecovery.checking
    static let checkingDetail = L.crashRecovery.checkingDetail
    static func downloading(_ version: String) -> String {
        return version.isEmpty ? L.crashRecovery.downloadingUpdate : L.crashRecovery.downloadingVersion(version)
    }
    static func downloaded(_ current: String, _ total: String) -> String {
        return L.crashRecovery.downloadProgress(current, total)
    }
    static let downloadStarting = L.crashRecovery.downloadStarting
    static func preparing(_ version: String) -> String {
        return version.isEmpty ? L.crashRecovery.preparingUpdate : L.crashRecovery.preparingVersion(version)
    }
    static let preparingDetail = L.crashRecovery.preparingDetail
    static func ready(_ version: String) -> String {
        return version.isEmpty ? L.crashRecovery.readyUpdate : L.crashRecovery.readyVersion(version)
    }
    static let readyDetail = L.crashRecovery.readyDetail
    static let installing = L.crashRecovery.installing
    static let installingDetail = L.crashRecovery.installingDetail
    static let upToDate = L.crashRecovery.upToDate
    static let upToDateDetail = L.crashRecovery.upToDateDetail
    static let failed = L.crashRecovery.failed
    static let failedDetail = L.crashRecovery.failedDetail
    static let appStore = L.crashRecovery.appStore
    static let appStoreDetail = L.crashRecovery.appStoreDetail
    static let website = L.crashRecovery.website
    static let websiteDetail = L.crashRecovery.websiteDetail
    static let update = L.crashRecovery.update
    static let downloadingButton = L.crashRecovery.downloadingButton
    static let preparingButton = L.crashRecovery.preparingButton
    static let install = L.crashRecovery.install
    static let installingButton = L.crashRecovery.installingButton
    static let checkAgain = L.crashRecovery.checkAgain
    static let tryAgain = L.crashRecovery.tryAgain
    static let openAppStore = L.crashRecovery.openAppStore
    static let openWebsite = L.crashRecovery.openWebsite
    static let continueAnyway = L.crashRecovery.continueAnyway
    static let quit = L.crashRecovery.quit
    static let websiteLink = L.crashRecovery.websiteLink
    static let reset = L.crashRecovery.reset
    static let resetTitle = L.crashRecovery.resetTitle
    static let resetText = L.crashRecovery.resetInfo
    static let resetConfirm = L.crashRecovery.resetConfirm
    static let cancel = L.crashRecovery.cancel
}

private func formattedSize(_ bytes: Int) -> String {
    return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

private func recoveryContent(update: CrashRecoveryUpdate, state: CrashRecoveryUpdateState, openedExternal: Bool) -> CrashRecoveryContent {
    switch update {
    case .appStore:
        return CrashRecoveryContent(symbol: .appStore, title: Text.appStore, detail: Text.appStoreDetail, progress: nil, primaryTitle: openedExternal ? Text.quit : Text.openAppStore, primaryEnabled: true, secondaryEnabled: true, showsWebsite: false, showsReset: true)
    case .website:
        return CrashRecoveryContent(symbol: .website, title: Text.website, detail: Text.websiteDetail, progress: nil, primaryTitle: openedExternal ? Text.quit : Text.openWebsite, primaryEnabled: true, secondaryEnabled: true, showsWebsite: false, showsReset: true)
    case .updater:
        switch state {
        case .checking:
            return CrashRecoveryContent(symbol: .activity, title: Text.checking, detail: Text.checkingDetail, progress: nil, primaryTitle: Text.update, primaryEnabled: false, secondaryEnabled: true, showsWebsite: true, showsReset: true)
        case let .downloading(version, current, total):
            let detail = total > 0 ? Text.downloaded(formattedSize(current), formattedSize(total)) : Text.downloadStarting
            let progress = total > 0 ? min(1, CGFloat(current) / CGFloat(total)) : 0
            return CrashRecoveryContent(symbol: .download, title: Text.downloading(version), detail: detail, progress: progress, primaryTitle: Text.downloadingButton, primaryEnabled: false, secondaryEnabled: true, showsWebsite: true, showsReset: true)
        case let .preparing(version):
            return CrashRecoveryContent(symbol: .activity, title: Text.preparing(version), detail: Text.preparingDetail, progress: nil, primaryTitle: Text.preparingButton, primaryEnabled: false, secondaryEnabled: true, showsWebsite: true, showsReset: true)
        case let .readyToInstall(version):
            return CrashRecoveryContent(symbol: .ready, title: Text.ready(version), detail: Text.readyDetail, progress: nil, primaryTitle: Text.install, primaryEnabled: true, secondaryEnabled: true, showsWebsite: true, showsReset: true)
        case .installing:
            return CrashRecoveryContent(symbol: .activity, title: Text.installing, detail: Text.installingDetail, progress: nil, primaryTitle: Text.installingButton, primaryEnabled: false, secondaryEnabled: true, showsWebsite: false, showsReset: false)
        case .upToDate:
            return CrashRecoveryContent(symbol: .upToDate, title: Text.upToDate, detail: Text.upToDateDetail, progress: nil, primaryTitle: Text.checkAgain, primaryEnabled: true, secondaryEnabled: true, showsWebsite: true, showsReset: true)
        case .failed:
            return CrashRecoveryContent(symbol: .warning, title: Text.failed, detail: Text.failedDetail, progress: nil, primaryTitle: Text.tryAgain, primaryEnabled: true, secondaryEnabled: true, showsWebsite: true, showsReset: true)
        }
    }
}

private final class CrashRecoveryWindowController: NSObject, NSWindowDelegate {
    private let update: CrashRecoveryUpdate
    private let window: Window
    private let view: CrashRecoveryView
    private let disposable = MetaDisposable()
    private var state: CrashRecoveryUpdateState = .checking
    private var pendingState: CrashRecoveryUpdateState?
    private var renderedContent: CrashRecoveryContent?
    private var openedExternal = false
    private var confirmingReset = false
    private let resetConfirmationOwner = NSObject()
    private var result: CrashRecoveryResult = .continueLaunch

    init?(update: CrashRecoveryUpdate, palette: ColorPalette) {
        let strings = CrashRecoveryStrings(title: Text.title, message: Text.message, continueTitle: Text.continueAnyway, websiteTitle: Text.websiteLink, resetTitle: Text.reset, confirmTitle: Text.resetTitle, confirmText: Text.resetText, confirmCancel: Text.cancel, confirmReset: Text.resetConfirm)
        guard let view = CrashRecoveryView(palette: palette, strings: strings) else {
            return nil
        }
        self.update = update
        self.view = view
        self.window = Window(contentRect: NSMakeRect(0, 0, CrashRecoveryView.width, 400), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.title = Text.title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        if #available(macOS 10.14, *) {
            window.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
        }
        window.backgroundColor = palette.background
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self
        window.contentView = view.loomView
    }

    func run() -> CrashRecoveryResult {
        view.primary = { [weak self] in
            self?.performPrimary()
        }
        view.secondary = { [weak self] in
            self?.finish(.continueLaunch)
        }
        view.website = { [weak self] in
            self?.openExternal(websiteURL)
        }
        view.reset = { [weak self] in
            self?.confirmReset()
        }
        view.confirmCancel = { [weak self] in
            self?.cancelResetConfirmation()
        }
        view.confirmReset = { [weak self] in
            self?.resetLocalData()
        }
        render(animated: false)
        if case let .updater(updater) = update {
            disposable.set(updater.state.start(next: { [weak self] state in
                CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                    self?.enqueue(state)
                }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }))
            updater.check()
        }
        window.set(handler: { [weak self] _ in
            guard let self = self else {
                return .invoked
            }
            if self.confirmingReset {
                self.cancelResetConfirmation()
            } else if !self.primaryQuits {
                self.performPrimary()
            }
            return .invoked
        }, with: self, for: .Return, priority: .high)
        window.set(handler: { [weak self] _ in
            guard let self = self else {
                return .invoked
            }
            if self.confirmingReset {
                self.cancelResetConfirmation()
            } else {
                self.performSecondary()
            }
            return .invoked
        }, with: self, for: .Escape, priority: .high)
        window.setContentSize(NSMakeSize(CrashRecoveryView.width, view.requiredHeight))
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let quitMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "q" {
                NSApp.terminate(nil)
                return nil
            }
            return event
        }
        Analytics.shared.screens.showStandalone(.appCrashRecovery, owner: self)
        NSApp.runModal(for: window)
        Analytics.shared.screens.hideStandalone(owner: self)
        if confirmingReset {
            Analytics.shared.screens.hideStandalone(owner: resetConfirmationOwner)
        }
        if let quitMonitor = quitMonitor {
            NSEvent.removeMonitor(quitMonitor)
        }
        disposable.dispose()
        window.removeAllHandlers(for: self)
        window.orderOut(nil)
        return result
    }

    private var primaryQuits: Bool {
        switch update {
        case .appStore, .website:
            return openedExternal
        case .updater:
            return false
        }
    }

    private var content: CrashRecoveryContent {
        return recoveryContent(update: update, state: state, openedExternal: openedExternal)
    }

    private func enqueue(_ state: CrashRecoveryUpdateState) {
        let scheduled = pendingState != nil
        pendingState = state
        guard !scheduled else {
            return
        }
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self = self, let pendingState = self.pendingState else {
                return
            }
            self.pendingState = nil
            self.state = pendingState
            self.render(animated: true)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func render(animated: Bool) {
        let content = self.content
        guard content != renderedContent else {
            return
        }
        renderedContent = content
        view.update(content: content, animated: animated)
    }

    private func performPrimary() {
        guard content.primaryEnabled else {
            return
        }
        switch update {
        case let .updater(updater):
            switch state {
            case .readyToInstall:
                updater.install()
            case .upToDate, .failed:
                updater.check()
            default:
                break
            }
        case .appStore, .website:
            if openedExternal {
                NSApp.terminate(nil)
            } else {
                let url: URL
                if case .appStore = update {
                    url = appStoreURL
                } else {
                    url = websiteURL
                }
                openExternal(url) { [weak self] in
                    self?.openedExternal = true
                    self?.render(animated: true)
                }
            }
        }
    }

    private func openExternal(_ url: URL, completion: @escaping () -> Void = {}) {
        confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
            if confirmed {
                NSWorkspace.shared.open(url)
                completion()
            }
        }
    }

    private func performSecondary() {
        guard content.secondaryEnabled else {
            return
        }
        finish(.continueLaunch)
    }

    private func confirmReset() {
        guard !confirmingReset else {
            return
        }
        confirmingReset = true
        Analytics.shared.screens.showStandalone(.appCrashRecoveryResetConfirmation, owner: resetConfirmationOwner)
        view.setConfirming(true, animated: true)
    }

    private func cancelResetConfirmation() {
        guard confirmingReset else {
            return
        }
        confirmingReset = false
        Analytics.shared.screens.hideStandalone(owner: resetConfirmationOwner)
        view.setConfirming(false, animated: true)
    }

    private func resetLocalData() {
        guard confirmingReset else {
            return
        }
        confirmingReset = false
        Analytics.shared.screens.hideStandalone(owner: resetConfirmationOwner)
        finish(.resetLocalData)
    }

    private func finish(_ result: CrashRecoveryResult) {
        self.result = result
        NSApp.stopModal()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if confirmingReset {
            cancelResetConfirmation()
        } else {
            performSecondary()
        }
        return false
    }
}
