#if !APP_STORE
import Foundation
import Sparkle
import SwiftSignalKit
import FeatureScreensUI
import TelegramUtils

enum UpdaterSource {
    case external(context: AccountContext?)
    case `internal`(context: AccountContext)

    func isSame(as other: UpdaterSource) -> Bool {
        switch (self, other) {
        case let (.external(lhs), .external(rhs)):
            return lhs === rhs
        case let (.internal(lhs), .internal(rhs)):
            return lhs === rhs
        default:
            return false
        }
    }
}

private let updateHost = UpdateHost(bundle: Bundle.main)
private let updateRefresh = MetaDisposable()
private let stagedUpdateTimeout: CFAbsoluteTime = 60 * 60
private var updateDomainHost: String?
private var updaterSource: UpdaterSource?
private var pendingUpdaterSource: (source: UpdaterSource, force: Bool)?

private var updateFeedURL: URL {
    return URL(string: Bundle.main.infoDictionary!["SUFeedURL"] as! String)!
}

private var updateChannelEnabled: Bool {
    return Bundle.main.object(forInfoDictionaryKey: "TelegramDisableUpdateChannel") as? Bool != true
}

private var updatesManagedByAdministrator: Bool {
    let defaults = UserDefaults.standard
    return defaults.objectIsForced(forKey: "TelegramDisableUpdates") && defaults.bool(forKey: "TelegramDisableUpdates")
}

func setAppUpdaterBaseDomain(_ domain: String?) {
    updateDomainHost = updateChannelEnabled ? domain.flatMap { URL(string: $0)?.host } : nil
}

func updateApplication(sharedContext: SharedAccountContext) {
    switch AppUpdater.loadingState {
    case let .readyToInstall(item):
        AppUpdater.cancelStaged()
        let text = L.appUpdate.updatedTo(item.versionTitle.lowercased()) + "\n\n" + item.updateText
        _ = (sharedContext.activeAccountsWithInfo |> take(1) |> mapToSignal { _, accounts -> Signal<Never, NoError> in
            return combineLatest(accounts.map { addAppUpdateText($0.account.postbox, applyText: text) }) |> ignoreValues
        } |> deliverOnMainQueue).start(completed: {
            AppUpdater.driver?.install(withToolAndRelaunch: true)
        })
    case .installing:
        break
    default:
        checkForAppUpdates()
    }
}

func appUpdateCheck() {
    checkForAppUpdates()
}

func appUpdateDownload() {
    AppUpdater.driver?.downloadUpdate()
}

func appUpdateInstall() {
    AppUpdater.driver?.install(withToolAndRelaunch: true)
}

func crashRecoveryUpdater() -> CrashRecoveryUpdater {
    let state: Signal<CrashRecoveryUpdateState, NoError> = appUpdateStateSignal |> map { state in
        switch state.loadingState {
        case .nonInited, .initializing:
            return .checking
        case let .loading(item, current, total):
            return .downloading(version: item.displayVersionString, current: current, total: total)
        case let .unarchiving(item):
            return .preparing(version: item.displayVersionString)
        case let .readyToInstall(item):
            return .readyToInstall(version: item.displayVersionString)
        case .installing:
            return .installing
        case .uptodate:
            return .upToDate
        case .failed:
            return .failed
        }
    }
    return CrashRecoveryUpdater(state: state, check: {
        updater_resetWithUpdaterSource(.external(context: nil))
    }, install: {
        if case .readyToInstall = AppUpdater.loadingState {
            AppUpdater.driver?.install(withToolAndRelaunch: true)
        }
    })
}

private func makeUpdateDriver(_ source: UpdaterSource) -> ExternalUpdateDriver {
    guard updateChannelEnabled, case let .internal(context) = source else {
        return ExternalUpdateDriver()
    }
    return InternalUpdateDriver(context: context)
}

private func stageNewerUpdate() {
    guard case let .readyToInstall(item) = AppUpdater.loadingState, let source = updaterSource, !AppUpdater.installNeedsAuthorization else {
        return
    }
    if AppUpdater.staged != nil {
        if CFAbsoluteTimeGetCurrent() - AppUpdater.stagedStartedAt < stagedUpdateTimeout {
            return
        }
        AppUpdater.cancelStaged()
    }
    let staged = makeUpdateDriver(source)
    staged.stagedOver = item
    AppUpdater.staged = staged
    AppUpdater.stagedStartedAt = CFAbsoluteTimeGetCurrent()
    staged.checkForUpdates(at: updateFeedURL, host: updateHost, domain: updateDomainHost)
}

private func checkForAppUpdates() {
    guard !updatesManagedByAdministrator else {
        return
    }
    #if !GITHUB
    let check = {
        switch AppUpdater.loadingState {
        case .readyToInstall:
            stageNewerUpdate()
        case .installing, .unarchiving, .loading:
            break
        default:
            AppUpdater.driver?.checkForUpdates(at: updateFeedURL, host: updateHost, domain: updateDomainHost)
        }
    }
    let signal: Signal<Never, NoError> = Signal { subscriber in
        check()
        subscriber.putCompletion()
        return EmptyDisposable
    } |> delay(20 * 60, queue: .mainQueue()) |> restart
    updateRefresh.set(signal.start())
    check()
    #endif
}

func applyPendingUpdaterSource() {
    guard !AppUpdater.loadingState.holdsUpdaterSource, let pending = pendingUpdaterSource else {
        return
    }
    updater_resetWithUpdaterSource(pending.source, force: pending.force)
}

func updater_resetWithUpdaterSource(_ source: UpdaterSource, force: Bool = true) {
    #if DEBUG
    guard ProcessInfo.processInfo.environment["TG_DEBUG_UPDATES"] == "1" else {
        return
    }
    #endif
    #if HARNESS
    guard case let .internal(context) = source.harnessSource else {
        return
    }
    let source: UpdaterSource = .internal(context: context)
    #endif
    AppUpdater.removeDownloadsFromEarlierLaunches()
    if updatesManagedByAdministrator {
        pendingUpdaterSource = nil
        AppUpdater.cancelStaged()
        AppUpdater.update { $0.withUpdatedLoadingState(.uptodate) }
        return
    }
    let state = AppUpdater.loadingState
    if state.holdsUpdaterSource {
        pendingUpdaterSource = (source, force || pendingUpdaterSource?.force == true)
        return
    }
    pendingUpdaterSource = nil
    if case .readyToInstall = state {
        updaterSource = source
        if force {
            checkForAppUpdates()
        }
        return
    }
    let sourceChanged = updaterSource?.isSame(as: source) != true
    if sourceChanged {
        updaterSource = source
        AppUpdater.driver = makeUpdateDriver(source)
    }
    if force, sourceChanged || state != .initializing {
        AppUpdater.update { $0.withUpdatedLoadingState(.initializing) }
        checkForAppUpdates()
    }
}

#if HARNESS
private extension UpdaterSource {
    var harnessSource: UpdaterSource? {
        switch self {
        case let .external(context):
            return context.map { .internal(context: $0) }
        case .internal:
            return self
        }
    }
}
#endif

private func alternateUpdaterSource(_ source: UpdaterSource) -> UpdaterSource? {
    guard updateChannelEnabled else {
        return nil
    }
    #if HARNESS
    return nil
    #else
    switch source {
    case let .external(context):
        #if STABLE || DEBUG || BETA
        return context.map { .internal(context: $0) }
        #else
        return nil
        #endif
    case let .internal(context):
        return .external(context: context)
    }
    #endif
}

func useAlternateUpdaterSource() {
    if let source = updaterSource, let alternate = alternateUpdaterSource(source) {
        updaterSource = alternate
    }
}

func trySwitchUpdaterBetweenSources() {
    guard pendingUpdaterSource == nil, let source = updaterSource, let alternate = alternateUpdaterSource(source) else {
        return
    }
    if case .internal = alternate {
        updater_resetWithUpdaterSource(alternate, force: true)
    } else {
        updater_resetWithUpdaterSource(alternate, force: false)
    }
}
#endif
