import AppKit
import Localization
import Foundation
import SwiftSignalKit
import TelegramCore

public struct DictatorApp: Equatable {
    public let url: URL
    public let version: String
    public let build: Int
    public let running: Bool

    public init(url: URL, version: String, build: Int, running: Bool) {
        self.url = url
        self.version = version
        self.build = build
        self.running = running
    }

    public init?(url: URL, running: Bool) {
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        guard info["CFBundleIdentifier"] as? String == DictatorInstall.bundleIdentifier else {
            return nil
        }
        self.init(url: url, version: info["CFBundleShortVersionString"] as? String ?? "1.0", build: (info["CFBundleVersion"] as? String).flatMap { Int($0) } ?? 1, running: running)
    }

    public var isLocal: Bool {
        return build <= 1
    }

    public var versionText: String {
        return isLocal ? L.dictator.installerLocalBuild(version) : L.dictator.installerVersionBuild(version, build)
    }
}

public enum DictatorTask: Equatable {
    case idle
    case checking
    case downloading(Int)
    case installing
    case quitting
    case removing
}

public enum DictatorNotice: Equatable {
    case upToDate
    case available(DictatorRelease)
    case local
    case installed(String)
    case updated(String)
    case uninstalled
    case failed(String)
}

public struct DictatorInstallerState: Equatable {
    public var app: DictatorApp?
    public var task: DictatorTask
    public var notice: DictatorNotice?

    public init(app: DictatorApp?, task: DictatorTask = .idle, notice: DictatorNotice? = nil) {
        self.app = app
        self.task = task
        self.notice = notice
    }
}

public final class DictatorInstaller {
    public static let shared = DictatorInstaller()
    public static var updatesSource = "qwekfojklhr"
    public static var runsOnThisMac: Bool {
        #if arch(arm64)
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0))
        #else
        return false
        #endif
    }
    public static var managesApp: Bool {
        return !LocalAgentClient.isSandboxed
    }
    static let stallTimeout: Double = 120
    static let quitTimeout: Double = 60

    private let statePromise: ValuePromise<DictatorInstallerState>
    private var current: DictatorInstallerState
    private let disposable = MetaDisposable()
    private let workQueue = Queue(name: "DictatorInstall")
    private var stall: SwiftSignalKit.Timer?
    private var quitWait: SwiftSignalKit.Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private init() {
        let initial = DictatorInstallerState(app: DictatorInstaller.lookup())
        current = initial
        statePromise = ValuePromise(initial, ignoreRepeated: true)
        let refresh: (Notification) -> Void = { [weak self] _ in
            self?.refresh()
        }
        observers.append((NotificationCenter.default, NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: refresh)))
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == DictatorInstall.bundleIdentifier {
                    self?.refresh()
                }
            }))
        }
    }

    deinit {
        for (center, token) in observers {
            center.removeObserver(token)
        }
        disposable.dispose()
    }

    public var state: Signal<DictatorInstallerState, NoError> {
        return statePromise.get()
    }

    public var value: DictatorInstallerState {
        return current
    }

    public static func lookup() -> DictatorApp? {
        let candidates: [URL]
        if #available(macOS 12.0, *) {
            candidates = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: DictatorInstall.bundleIdentifier)
        } else {
            candidates = NSWorkspace.shared.urlForApplication(withBundleIdentifier: DictatorInstall.bundleIdentifier).map { [$0] } ?? []
        }
        guard let url = candidates.first(where: { DictatorInstall.counts($0) }) else {
            return nil
        }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: DictatorInstall.bundleIdentifier).isEmpty
        return DictatorApp(url: url, running: running)
    }

    public static func decide(app: DictatorApp?, newest: DictatorRelease?) -> DictatorNotice {
        guard let app else {
            return .failed(L.dictator.installerDictatorIsNotInstalled)
        }
        if app.isLocal {
            return .local
        }
        guard let newest, newest.build > app.build else {
            return .upToDate
        }
        return .available(newest)
    }

    private func log(_ text: String) {
        Logger.shared.log("Dictator install", text)
    }

    private func update(_ f: (inout DictatorInstallerState) -> Void) {
        var next = current
        f(&next)
        current = next
        statePromise.set(next)
    }

    public func refresh() {
        let app = DictatorInstaller.lookup()
        update { $0.app = app }
    }

    public func open() {
        guard let url = current.app?.url ?? DictatorInstaller.lookup()?.url else {
            return
        }
        log("opening \(url.path)")
        NSWorkspace.shared.open(url)
    }

    public func clearNotice() {
        update { $0.notice = nil }
    }

    public func install(account: Account, openRelease: @escaping (String) -> Void) {
        guard current.task == .idle else {
            return
        }
        refresh()
        if current.app != nil {
            open()
            return
        }
        guard DictatorInstaller.managesApp else {
            showReleasePage(account: account, open: openRelease)
            return
        }
        log("installing")
        update {
            $0.task = .checking
            $0.notice = nil
        }
        armStall()
        disposable.set((newest(account: account) |> mapToSignal { [weak self] release -> Signal<(DictatorRelease, String), InternalUpdaterError> in
            guard let self else {
                return .complete()
            }
            return self.download(release, account: account)
        } |> deliverOnMainQueue).start(next: { [weak self] release, path in
            DictatorAssetFetcher.shared.prefetchSetupAssets(account: account, build: release.build)
            self?.downloaded(release, path: path, replacing: nil)
        }, error: { [weak self] error in
            self?.fail(DictatorInstaller.text(error))
        }))
    }

    public func checkForUpdates(account: Account) {
        guard current.task == .idle else {
            return
        }
        refresh()
        log("checking for updates")
        update {
            $0.task = .checking
            $0.notice = nil
        }
        armStall()
        disposable.set((newest(account: account) |> deliverOnMainQueue).start(next: { [weak self] release in
            guard let self, self.current.task == .checking else {
                return
            }
            self.stopStall()
            let notice = DictatorInstaller.decide(app: self.current.app, newest: release)
            self.log("check: \(notice)")
            self.update {
                $0.task = .idle
                $0.notice = notice
            }
        }, error: { [weak self] error in
            self?.fail(DictatorInstaller.text(error))
        }))
    }

    public func showReleasePage(account: Account, open: @escaping (String) -> Void) {
        guard current.task == .idle else {
            return
        }
        log("opening the release page")
        update {
            $0.task = .checking
            $0.notice = nil
        }
        armStall()
        disposable.set((newest(account: account) |> deliverOnMainQueue).start(next: { [weak self] release in
            guard let self, self.current.task == .checking else {
                return
            }
            self.stopStall()
            self.update { $0.task = .idle }
            guard let link = release.internalUrl, DictatorInstaller.location(link) != nil else {
                self.fail(L.dictator.installerTheReleaseCouldNotBeOpened)
                return
            }
            self.log("release page \(release.build): \(link)")
            open(link)
            DictatorAssetFetcher.shared.prefetchSetupAssets(account: account, build: release.build)
        }, error: { [weak self] error in
            self?.fail(DictatorInstaller.text(error))
        }))
    }

    public func update(to release: DictatorRelease, account: Account, openRelease: @escaping (String) -> Void) {
        guard DictatorInstaller.managesApp else {
            showReleasePage(account: account, open: openRelease)
            return
        }
        guard current.task == .idle, let app = current.app, !app.isLocal, release.build > app.build else {
            return
        }
        log("updating to \(release.build)")
        update {
            $0.task = .downloading(0)
            $0.notice = nil
        }
        armStall()
        disposable.set((download(release, account: account) |> deliverOnMainQueue).start(next: { [weak self] release, path in
            DictatorAssetFetcher.shared.prefetchSetupAssets(account: account, build: release.build)
            self?.downloaded(release, path: path, replacing: app)
        }, error: { [weak self] error in
            self?.fail(DictatorInstaller.text(error))
        }))
    }

    public func uninstall() {
        guard DictatorInstaller.managesApp, current.task == .idle, let app = current.app else {
            return
        }
        log("uninstalling \(app.url.path)")
        update { $0.notice = nil }
        quit(app.url) { [weak self] quit in
            guard let self else {
                return
            }
            guard quit else {
                self.fail(L.dictator.installerDictatorDidNotQuitQuitItFromItsMenu)
                return
            }
            self.update { $0.task = .removing }
            self.armStall(30, L.dictator.installerDictatorCouldNotBeMovedToTheTrashIn)
            self.workQueue.async { [weak self] in
                let result = Result(catching: { try FileManager.default.trashItem(at: app.url, resultingItemURL: nil) })
                Queue.mainQueue().async {
                    guard let self, self.current.task == .removing else {
                        return
                    }
                    self.stopStall()
                    switch result {
                    case .success:
                        self.log("moved \(app.url.path) to the Trash")
                        self.update {
                            $0.task = .idle
                            $0.notice = .uninstalled
                            $0.app = DictatorInstaller.lookup()
                        }
                    case let .failure(error):
                        self.fail(L.dictator.installerDictatorCouldNotBeMovedToTheTrash(error.localizedDescription))
                    }
                }
            }
        }
    }

    private func newest(account: Account) -> Signal<DictatorRelease, InternalUpdaterError> {
        return DictatorChannel.appcast(account: account, source: DictatorInstaller.updatesSource)
            |> timeout(60.0, queue: .concurrentDefaultQueue(), alternate: .fail(.xmlLoad))
            |> mapToSignal { data -> Signal<DictatorRelease, InternalUpdaterError> in
                guard let release = DictatorInstall.newest(DictatorInstall.parse(data)) else {
                    return .fail(.generic)
                }
                return .single(release)
            }
    }

    private func download(_ release: DictatorRelease, account: Account) -> Signal<(DictatorRelease, String), InternalUpdaterError> {
        guard let link = release.internalUrl, let location = DictatorInstaller.location(link) else {
            return .fail(.generic)
        }
        return downloadAppUpdate(account: account, source: location.username, messageId: location.messageId)
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] result -> Signal<(DictatorRelease, String), InternalUpdaterError> in
                switch result {
                case let .started(total):
                    self?.progress(0, total)
                    return .complete()
                case let .progress(current, total):
                    self?.progress(current, total)
                    return .complete()
                case let .finished(path):
                    return .single((release, path))
                }
            }
    }

    static func location(_ link: String) -> (username: String, messageId: Int32)? {
        guard let url = URL(string: link), let host = url.host, ["t.me", "telegram.me"].contains(host) else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, let messageId = Int32(parts[1]) else {
            return nil
        }
        return (parts[0], messageId)
    }

    private static func text(_ error: InternalUpdaterError) -> String {
        switch error {
        case .xmlLoad:
            return L.dictator.installerListOfDictatorBuildsCouldNotBeLoaded
        case .archiveLoad:
            return L.dictator.installerDictatorCouldNotBeDownloaded
        case .generic:
            return L.dictator.installerNoDictatorBuildForThisMacWasFound
        }
    }

    private func progress(_ value: Int, _ total: Int) {
        switch current.task {
        case .checking, .downloading:
            armStall()
            let percent = total > 0 ? min(100, value * 100 / total) : 0
            update { $0.task = .downloading(percent) }
        default:
            break
        }
    }

    private func downloaded(_ release: DictatorRelease, path: String, replacing app: DictatorApp?) {
        switch current.task {
        case .checking, .downloading:
            break
        default:
            return
        }
        stopStall()
        log("downloaded \(release.build)")
        let finish: () -> Void = { [weak self] in
            self?.place(release, path: path, replacing: app)
        }
        if let app, app.running {
            quit(app.url) { [weak self] quit in
                guard quit else {
                    self?.fail(L.dictator.installerDictatorDidNotQuitSoItWasNotUpdated)
                    return
                }
                finish()
            }
        } else {
            finish()
        }
    }

    private func place(_ release: DictatorRelease, path: String, replacing app: DictatorApp?) {
        update { $0.task = .installing }
        armStall(DictatorInstall.unzipTimeout + 60, L.dictator.installerInstallingTookTooLong)
        let folder = app?.url.deletingLastPathComponent() ?? DictatorInstall.destination()
        let name = app?.url.lastPathComponent
        workQueue.async { [weak self] in
            let result = DictatorInstall.install(archive: URL(fileURLWithPath: path), release: release, into: folder, name: name)
            Queue.mainQueue().async {
                self?.placed(result, release: release, updating: app != nil)
            }
        }
    }

    private func placed(_ result: Result<URL, DictatorInstallError>, release: DictatorRelease, updating: Bool) {
        guard current.task == .installing else {
            return
        }
        stopStall()
        disposable.set(nil)
        switch result {
        case let .success(url):
            log("installed \(release.build) at \(url.path)")
            if DictatorInstall.isQuarantined(url.path) {
                log("\(url.path) is still quarantined, so macOS will run it from a temporary copy")
            }
            update {
                $0.task = .idle
                $0.notice = updating ? .updated(release.title) : .installed(release.title)
                $0.app = DictatorApp(url: url, running: false) ?? DictatorInstaller.lookup()
            }
            NSWorkspace.shared.open(url)
        case let .failure(error):
            fail(error.text)
        }
    }

    private func quit(_ url: URL, completion: @escaping (Bool) -> Void) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: DictatorInstall.bundleIdentifier).filter {
            DictatorInstall.runs($0.bundleURL, from: url)
        }
        guard !running.isEmpty else {
            completion(true)
            return
        }
        update { $0.task = .quitting }
        running.forEach { $0.terminate() }
        let started = CFAbsoluteTimeGetCurrent()
        quitWait?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: { [weak self] in
            guard let self else {
                return
            }
            if running.allSatisfy(\.isTerminated) {
                self.quitWait?.invalidate()
                self.quitWait = nil
                completion(true)
            } else if CFAbsoluteTimeGetCurrent() - started > DictatorInstaller.quitTimeout {
                self.quitWait?.invalidate()
                self.quitWait = nil
                completion(false)
            }
        }, queue: .mainQueue())
        quitWait = timer
        timer.start()
    }

    private func armStall(_ timeout: Double = DictatorInstaller.stallTimeout, _ message: String = L.dictator.installerDownloadMadeNoProgressForMinutes) {
        stall?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
            self?.fail(message)
        }, queue: .mainQueue())
        stall = timer
        timer.start()
    }

    private func stopStall() {
        stall?.invalidate()
        stall = nil
    }

    private func fail(_ message: String) {
        guard current.task != .idle else {
            return
        }
        disposable.set(nil)
        stopStall()
        quitWait?.invalidate()
        quitWait = nil
        log("failed: \(message)")
        update {
            $0.task = .idle
            $0.notice = .failed(message)
            $0.app = DictatorInstaller.lookup()
        }
    }
}
