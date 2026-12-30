import AppUpdates
import AppWiring
import FeatureScreensUI
import Foundation
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

final class StartUpdates {
    #if os(Windows)
    private static let program = "Telegram.exe"
    #else
    private static let program = "Telegram"
    #endif
    private static let interval: TimeInterval = 20 * 60
    static var installation: UpdateInstallation { UpdateInstallation(folder: Bundle.main.bundleURL, program: program) }

    private let state: ValuePromise<LoomAppUpdate>, recoveryState = ValuePromise<CrashRecoveryUpdateState>(.checking, ignoreRepeated: true)
    private let source: AppUpdater.Source?, build: String?, installation = StartUpdates.installation, install: () -> Void
    private var updater: AppUpdater?, timer: Foundation.Timer?
    private var ready: LoomAppUpdate?, readyBuild: String?, isInstalling = false
    var states: Signal<LoomAppUpdate, NoError> { state.get() }
    var recovery: CrashRecoveryUpdate {
        guard let updater else { return .website }
        return .updater(CrashRecoveryUpdater(state: recoveryState.get(), check: updater.check) { [self] in perform(.installUpdate) })
    }

    init(_ information: [String: Any] = Bundle.main.infoDictionary ?? [:], install: @escaping () -> Void) {
        (source, build, self.install) = (Self.source(information), information["CFBundleVersion"] as? String, install)
        state = ValuePromise(LoomAppUpdate(status: source == nil ? "unavailable" : "uptodate"), ignoreRepeated: true)
    }

    deinit { timer?.invalidate() }

    static func source(_ information: [String: Any]) -> AppUpdater.Source? {
        guard let feed = (information["SUFeedURL"] as? String).flatMap(URL.init(string:)), feed.isFileURL || feed.scheme == "https",
              let key = (information["SUPublicEDKey"] as? String).flatMap({ Data(base64Encoded: $0) }), key.count == 32,
              let build = information["CFBundleVersion"] as? String else { return nil }
        return AppUpdater.Source(feed: feed, publicKey: key, build: build)
    }

    func start() {
        if let build { DispatchQueue.main.async { [installation] in installation.confirmStart(build: build) } }
        guard let source, updater == nil else { return }
        guard installation.isWritable else { return state.set(Self.shown(.failed(UpdateFailure.notWritable.localizedDescription))) }
        guard installation.claim() else { return }
        _ = installation.recover()
        updater = AppUpdater(source, installation: installation) { [weak self] in
            guard let self, !isInstalling else { return }
            if case let .ready(item) = $0 { show(Self.shown($0), build: item.build) } else { show(Self.shown($0)) }
            recoveryState.set(Self.recovery($0))
        }
        timer = Foundation.Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in self?.updater?.check() }
        updater?.check()
    }

    func show(_ update: LoomAppUpdate, build: String? = nil) {
        (ready, readyBuild) = update.status == "ready" ? (update, build) : (nil, nil)
        state.set(update)
    }

    static func shown(_ state: AppUpdater.State) -> LoomAppUpdate {
        func shown(_ status: String, _ item: UpdateItem, received: Int64 = 0) -> LoomAppUpdate {
            LoomAppUpdate(status: status, downloadedBytes: Int(received), totalBytes: Int(item.length), version: "Version \(item.version) (\(item.build))", text: item.notes, critical: item.isCritical)
        }
        switch state {
        case .checking: return LoomAppUpdate(status: "checking")
        case .upToDate: return LoomAppUpdate(status: "uptodate")
        case let .downloading(item, received): return shown("downloading", item, received: received)
        case let .preparing(item): return shown("unarchiving", item)
        case let .ready(item): return shown("ready", item)
        case let .failed(error): return LoomAppUpdate(status: "failed", error: error)
        }
    }

    static func recovery(_ state: AppUpdater.State) -> CrashRecoveryUpdateState {
        switch state {
        case .checking: return .checking
        case .upToDate: return .upToDate
        case let .downloading(item, received): return .downloading(version: item.version, current: Int(received), total: Int(item.length))
        case let .preparing(item): return .preparing(version: item.version)
        case let .ready(item): return .readyToInstall(version: item.version)
        case .failed: return .failed
        }
    }

    func perform(_ action: LoomAppDataAction, accounts: Signal<[TelegramEngine], NoError> = .single([])) {
        switch action {
        case .downloadUpdate where source == nil: execute(inapp: .external(link: websiteURL.absoluteString, false))
        case .checkUpdate, .downloadUpdate: updater?.check()
        case .installUpdate, .installUpdateWithNotes:
            AppQuit.asking { [self] in
                guard let ready, !isInstalling, updater?.beginInstall(readyBuild) != false else { return }
                isInstalling = true
                state.set(LoomAppUpdate(status: "installing"))
                recoveryState.set(.installing)
                installAppUpdate(version: ready.version, notes: ready.text, withNotes: action == .installUpdateWithNotes, accounts: accounts, install: install)
            }
        default: break
        }
    }

    func installAfterExit(_ arguments: [String]) throws {
        if isInstalling { try installation.installAfterExit(arguments) }
    }
}
