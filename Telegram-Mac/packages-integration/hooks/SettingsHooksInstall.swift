import AppWiring
import PlatformServices
import ChatHistoryModel
import ChatUI
import ChatModeTypes
import Postbox
import SettingsUI
import SwiftSignalKit
import LoomTelegramAPI
import TelegramCore
import ThemeSettings
import Foundation
import FeatureScreensUI
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomUI
import SceneEffects
#if !APP_STORE
import Sparkle
#endif
import TelegramContext
import TelegramCoreBackend
import TelegramMedia
import TelegramTheme
import TelegramUtils

func installSettingsUIHooks() {
    var hooks = AppHooks.settings(appUpdateState: {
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
    })
    hooks.makeStatusOverlayEffect = { context, name, width, height in
        let parts = name.split(separator: ":"), size = CGSize(width: width, height: height)
        guard parts.count == 2, let fileId = Int64(parts[1]) else { return nil }
        switch parts[0] {
        case "sticker":
            return InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size)
        case "effect":
            let frame = CGRect(origin: .zero, size: size)
            return CustomReactionEffect(frame: frame, context: context, fileId: fileId).map(CustomReactionOverlay.init)
        default:
            return nil
        }
    }
    SettingsHooks.install(hooks)
    HiddenSpaceRevealTransition.makeEffect = { host, point, cellSize in
        guard let view = (host as? LoomHost)?.appKitView else { return nil }
        let effect = RadialDustView(panel: view, host: view, originView: view, origin: point, cellSize: cellSize)
        return (effect.snapshot, { [weak view] cover in
            cover.autoresizingMask = [.width, .height]
            view?.addSubview(cover)
        }, { effect.start(backdrop: $0, firstFrame: $1, completion: $2) }, effect.cancel)
    }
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
        case let .loading(item, current, total): return LoomAppUpdate(status: "downloading", downloadedBytes: current, totalBytes: total, version: item.versionTitle, text: item.updateText)
        case .uptodate: return LoomAppUpdate(status: "uptodate")
        case let .unarchiving(item): return LoomAppUpdate(status: "unarchiving", version: item.versionTitle, text: item.updateText)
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
        execute(inapp: inAppLink.external(link: itunesAppLink, false))
        storeUpdateDismissed.putNext(false)
    }
}
#endif

extension InlineStickerItemLayer: @retroactive LoomOverlayEffect {
    public var layer: CALayer { self }
    public func play(finished: @escaping () -> Void) {}
}
