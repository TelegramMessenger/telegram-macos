import AppWiring
import FeatureScreensUI
import Foundation
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SceneEffects
import SettingsUI
import SwiftSignalKit
import TelegramCoreBackend
import TelegramUtils

func installSettingsUIHooks() {
    HiddenSpaceRevealTransition.makeEffect = { host, point, cellSize in
        guard let view = (host as? LoomHost)?.appKitView else { return nil }
        let effect = RadialDustView(panel: view, host: view, originView: view, origin: point, cellSize: cellSize)
        return (effect.snapshot, { [weak view] cover in
            cover.autoresizingMask = [.width, .height]
            view?.addSubview(cover)
        }, { effect.start(backdrop: $0, firstFrame: $1, completion: $2) }, effect.cancel)
    }
}

func loomAppUpdateState() -> Signal<Value?, NoError>? {
    #if APP_STORE
    return nil
    #else
    return appUpdateStateSignal |> map { state in
        switch state.loadingState {
        case .loading:
            return .record(["status": "downloading", "percent": .int(state.loadingState.downloadPercent)])
        case let .readyToInstall(item), let .unarchiving(item):
            return .record(["status": "version", "displayVersion": .string(item.displayVersionString), "buildVersion": .string(item.versionString)])
        case .failed:
            return .record(["status": "failed"])
        default:
            return .record(["status": "idle"])
        }
    }
    #endif
}

private var keyboardShortcutsMenuSync: Disposable?
private var keyboardShortcutsLaunchObserver: NSObjectProtocol?

func installKeyboardShortcuts() {
    KeyboardShortcutsCatalog.install()
    let shortcuts = Shortcuts.shared
    keyboardShortcutsLaunchObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didFinishLaunching), object: nil, queue: .main) { _ in
        keyboardShortcutsMenuSync = shortcuts.changes.start(next: { _ in
            guard let menu = Platform.current.application.nativeMainMenu, shortcuts.isCatalogLoaded || shortcuts.isCustomized else { return }
            shortcuts.applyMenuEquivalents(to: menu)
        })
    }
}

#if !APP_STORE
func loomAppUpdates() -> Signal<LoomAppUpdate, NoError> {
    appUpdateStateSignal |> map { state in
        switch state.loadingState {
        case let .failed(error): return LoomAppUpdate(status: "failed", error: error.localizedDescription)
        case .initializing, .nonInited: return LoomAppUpdate(status: "checking")
        case let .loading(item, current, total): return LoomAppUpdate(status: "downloading", downloadedBytes: current, totalBytes: total, version: item.versionTitle, text: item.updateText, critical: item.isCritical)
        case .uptodate: return LoomAppUpdate(status: "uptodate")
        case let .unarchiving(item): return LoomAppUpdate(status: "unarchiving", version: item.versionTitle, text: item.updateText, critical: item.isCritical)
        case let .readyToInstall(item): return LoomAppUpdate(status: "ready", version: item.versionTitle, text: item.updateText, critical: item.isCritical)
        case .installing: return LoomAppUpdate(status: "installing")
        }
    }
}

func loomAppUpdateAction(_ action: LoomAppDataAction) {
    switch action {
    case .checkUpdate: appUpdateCheck()
    case .downloadUpdate: appUpdateDownload()
    case .installUpdate: appUpdateInstall()
    case .installUpdateWithNotes:
        if let shared = appDelegate?.sharedApplicationContextValue?.sharedContext { updateApplication(sharedContext: shared) }
    default: return
    }
}
#else
func loomAppUpdates() -> Signal<LoomAppUpdate, NoError> {
    storeUpdateAvailability() |> map { LoomAppUpdate(status: $0 ? "ready" : "uptodate", store: true) }
}
func loomAppUpdateAction(_ action: LoomAppDataAction) {
    if action == .installUpdateWithNotes {
        execute(inapp: .external(link: itunesAppLink, false))
        storeUpdateDismissed.putNext(false)
    }
}
#endif
