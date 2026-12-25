import PlatformServices
#if !APP_STORE
import Foundation
import Sparkle
import SwiftSignalKit
import FoundationUtils

enum AppUpdateLoadingState: Equatable {
    case nonInited
    case initializing
    case loading(item: SUAppcastItem, current: Int, total: Int)
    case readyToInstall(SUAppcastItem)
    case uptodate
    case unarchiving(SUAppcastItem)
    case installing
    case failed(NSError)

    var downloadPercent: Int {
        guard case let .loading(_, current, total) = self, total > 0 else {
            return 0
        }
        return Int(Double(current) / Double(total) * 100)
    }

    var holdsUpdaterSource: Bool {
        switch self {
        case .loading, .unarchiving, .installing:
            return true
        default:
            return false
        }
    }
}

struct AppUpdateState: Equatable {
    let items: [SUAppcastItem]
    let loadingState: AppUpdateLoadingState

    func withUpdatedItems(_ items: [SUAppcastItem]) -> AppUpdateState {
        return AppUpdateState(items: items, loadingState: loadingState)
    }

    func withUpdatedLoadingState(_ loadingState: AppUpdateLoadingState) -> AppUpdateState {
        return AppUpdateState(items: items, loadingState: loadingState)
    }
}

var appUpdateStateSignal: Signal<AppUpdateState, NoError> {
    return AppUpdater.stateSignal
}

@discardableResult
func updateAppIfNeeded(completion: @escaping () -> Void = {}) -> Bool {
    switch AppUpdater.loadingState {
    case .readyToInstall, .installing:
        return AppUpdater.driver?.installAtTermination(completion: completion) ?? false
    default:
        return false
    }
}

enum AppUpdater {
    private static let initialState = AppUpdateState(items: [], loadingState: .nonInited)
    private static let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    private static let stateValue = Atomic(value: initialState)
    private static let launchDate = Date()
    private static var sweptEarlierLaunches = false

    static var driver: ExternalUpdateDriver? {
        didSet {
            if oldValue !== driver {
                oldValue?.abortUpdate()
            }
        }
    }
    static var staged: ExternalUpdateDriver?
    static var stagedStartedAt: CFAbsoluteTime = 0

    static var stateSignal: Signal<AppUpdateState, NoError> {
        return statePromise.get()
    }

    static var loadingState: AppUpdateLoadingState {
        return stateValue.with { $0.loadingState }
    }

    static func update(_ f: (AppUpdateState) -> AppUpdateState) {
        let state = stateValue.modify(f)
        statePromise.set(state)
        if !state.loadingState.holdsUpdaterSource {
            DispatchQueue.main.async {
                applyPendingUpdaterSource()
            }
        }
    }

    static var installNeedsAuthorization: Bool {
        let manager = FileManager.default
        let bundlePath = Bundle.main.bundlePath
        guard manager.isWritableFile(atPath: bundlePath), manager.isWritableFile(atPath: (bundlePath as NSString).deletingLastPathComponent),
              let attributes = try? manager.attributesOfItem(atPath: bundlePath),
              let owner = attributes[.ownerAccountID] as? NSNumber, let group = attributes[.groupOwnerAccountID] as? NSNumber else {
            return true
        }
        let probe = (NSTemporaryDirectory() as NSString).appendingPathComponent("tg-update-permission-" + UUID().uuidString)
        guard manager.createFile(atPath: probe, contents: Data()) else {
            return true
        }
        defer {
            try? manager.removeItem(atPath: probe)
        }
        return (try? manager.setAttributes([.ownerAccountID: owner, .groupOwnerAccountID: group], ofItemAtPath: probe)) == nil
    }

    static func promote(_ candidate: ExternalUpdateDriver) {
        guard staged === candidate, case .readyToInstall = loadingState else {
            if staged === candidate {
                staged = nil
            }
            candidate.abortUpdate()
            return
        }
        staged = nil
        candidate.stagedOver = nil
        driver = candidate
        update { $0.withUpdatedLoadingState(.readyToInstall(candidate.updateItem)) }
        removeDownloads(createdBefore: Date(), keepingNewest: true)
    }

    static func drop(_ candidate: ExternalUpdateDriver, failed: Bool) {
        guard staged === candidate else {
            return
        }
        staged = nil
        candidate.abortUpdate()
        if failed {
            useAlternateUpdaterSource()
        }
    }

    static func cancelStaged() {
        let candidate = staged
        staged = nil
        candidate?.abortUpdate()
    }

    static func removeDownloadsFromEarlierLaunches() {
        guard !sweptEarlierLaunches else {
            return
        }
        sweptEarlierLaunches = true
        removeDownloads(createdBefore: launchDate, keepingNewest: false)
    }

    static func removeDownloads(createdBefore cutoff: Date, keepingNewest: Bool) {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier, let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return
        }
        let root = UpdateDownloadsSweep.directory(bundleIdentifier: bundleIdentifier, caches: caches)
        resourcesQueue.async {
            UpdateDownloadsSweep.sweep(root, createdBefore: cutoff, keepingNewest: keepingNewest)
        }
    }
}

class ExternalUpdateDriver: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    private enum Phase {
        case idle
        case fetching(UUID)
        case checking
        case confirming(() -> Void)
        case ready((SPUUserUpdateChoice) -> Void)
        case installing
        case handedOff(retry: (() -> Void)?)
        case aborted
    }

    var stagedOver: SUAppcastItem?
    fileprivate(set) var updateItem: SUAppcastItem!
    fileprivate var feedURL: URL?
    fileprivate var feedHost: UpdateHost?
    fileprivate var feedDomain: String?
    fileprivate var archVariants: [String: String] = [:]
    private var phase = Phase.idle
    private var sparkleUpdater: SPUUpdater?
    private var feedTask: UpdateDownload?
    private var workDirectory: URL?
    private var localFeed: URL?
    private var localArchive: URL?
    private var hostFacts = UpdateArchitecture.HostFacts.unknown
    private var cancelDownload: (() -> Void)?
    private var confirmedByUser = false
    private var selectedDelta = false
    private var received: UInt64 = 0
    private var expected: UInt64 = 0
    private var terminationCompletion: (() -> Void)?
    private var terminationTimeout: DispatchWorkItem?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(removeWorkDirectory), name: Platform.current.application.notification(.willTerminate), object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        terminationTimeout?.cancel()
        feedTask?.cancel()
        removeWorkDirectory()
    }

    @objc private func removeWorkDirectory() {
        if let workDirectory {
            try? FileManager.default.removeItem(at: workDirectory)
        }
        workDirectory = nil
        localArchive = nil
        localFeed = nil
    }

    private var isStaging: Bool {
        return stagedOver != nil
    }

    private var isAborted: Bool {
        if case .aborted = phase {
            return true
        }
        return false
    }

    var isCurrentDriver: Bool {
        return AppUpdater.driver === self
    }

    func updateSharedState(_ f: (AppUpdateState) -> AppUpdateState) {
        if isCurrentDriver {
            AppUpdater.update(f)
        }
    }

    func prepareFeed(at url: URL, host: UpdateHost, domain: String?) -> UUID? {
        guard sparkleUpdater?.sessionInProgress != true else {
            return nil
        }
        feedTask?.cancel()
        feedTask = nil
        let generation = UUID()
        phase = .fetching(generation)
        feedURL = url
        feedHost = host
        feedDomain = domain
        updateSharedState { $0.withUpdatedLoadingState(.initializing) }
        return generation
    }

    func receiveFeed(_ data: Data, generation: UUID) {
        guard case .fetching(generation) = phase, let host = feedHost else {
            return
        }
        let key = host.publicKey ?? SignedUpdateFeed.publicKey
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let content = SignedUpdateFeed.content(data, publicKey: key)
            let parsed = content.flatMap { UpdateAppcast.parse($0, hostVersion: host.version ?? "0") }
            let facts = parsed.map { UpdateArchitecture.needsHostFacts($0) ? UpdateArchitecture.hostFacts(bundleURL: host.bundle.bundleURL) : .unknown } ?? .unknown
            DispatchQueue.main.async { [weak self] in
                self?.startSession(feed: data, verified: content != nil, appcast: parsed, facts: facts, host: host, generation: generation)
            }
        }
    }

    private func startSession(feed: Data, verified: Bool, appcast: SUAppcast?, facts: UpdateArchitecture.HostFacts, host: UpdateHost, generation: UUID) {
        guard case .fetching(generation) = phase else {
            return
        }
        phase = .checking
        feedTask = nil
        guard verified else {
            abortUpdateWithError(UpdateAppcast.failure(.signatureError, "The update feed signature is not valid"))
            return
        }
        guard let appcast else {
            abortUpdateWithError(UpdateAppcast.failure(.appcastParseError, "An error occurred while parsing the signed update feed"))
            return
        }
        if let ready = stagedOver, !UpdateAppcast.hasNewerUpdate(in: appcast, than: ready.versionString) {
            AppUpdater.drop(self, failed: false)
            return
        }
        hostFacts = facts
        do {
            let manager = FileManager.default
            let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tg-updater", isDirectory: true)
            try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            if let previous = workDirectory {
                try? manager.removeItem(at: previous)
            }
            localArchive = nil
            workDirectory = directory
            let feedFile = directory.appendingPathComponent("versions.xml")
            try feed.write(to: feedFile, options: .atomic)
            localFeed = feedFile
            let updater = SPUUpdater(hostBundle: host.bundle, applicationBundle: host.bundle, userDriver: self, delegate: self)
            guard UpdateAppcast.isAvailable, let identifier = host.bundle.bundleIdentifier else {
                throw UpdateAppcast.failure(.installationError, "The update installer adapter is unavailable")
            }
            UpdateAppcast.configure(updater, identifier: identifier)
            sparkleUpdater = updater
            try updater.start()
            _ = updater.clearFeedURLFromUserDefaults()
            updater.automaticallyChecksForUpdates = false
            updater.automaticallyDownloadsUpdates = false
            updater.checkForUpdates()
        } catch {
            abortUpdateWithError(error)
        }
    }

    func failFeed(_ error: Error, generation: UUID) {
        if case .fetching(generation) = phase {
            abortUpdateWithError(error)
        }
    }

    func checkForUpdates(at url: URL, host: UpdateHost, domain: String?) {
        guard let generation = prepareFeed(at: url, host: host, domain: domain) else {
            return
        }
        let deliver: (Result<Data, Error>) -> Void = { [weak self] result in
            switch result {
            case let .success(data):
                self?.receiveFeed(data, generation: generation)
            case let .failure(error):
                self?.failFeed((error as? UpdateDownload.Failure).map { UpdateAppcast.failure(.downloadError, $0.localizedDescription) } ?? error, generation: generation)
            }
        }
        if url.isFileURL {
            DispatchQueue.global(qos: .utility).async {
                let result = Result { try UpdateFeed.read(url) }
                DispatchQueue.main.async {
                    deliver(result)
                }
            }
        } else {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.setValue("application/rss+xml,*/*;q=0.1", forHTTPHeaderField: "Accept")
            feedTask = .feed(request, completion: deliver)
        }
    }

    func bestValidUpdate(in appcast: SUAppcast, for updater: SPUUpdater) -> SUAppcastItem? {
        let current = stagedOver?.versionString ?? feedHost?.version ?? "0"
        let valid = appcast.items.filter(UpdateAppcast.eligible)
        guard let best = valid.max(by: { UpdateAppcast.isNewer($1.versionString, than: $0.versionString) }), UpdateAppcast.isNewer(best.versionString, than: current) else {
            return SUAppcastItem.empty()
        }
        let (items, variants) = UpdateArchitecture.items([best], installedVersion: feedHost?.version, facts: hostFacts)
        archVariants = variants
        guard let full = items.first else {
            return SUAppcastItem.empty()
        }
        UpdateArchitecture.forgetFallbacks(olderThan: full.versionString)
        updateSharedState { $0.withUpdatedItems(items) }
        guard let delta = full.deltaUpdates?[feedHost?.version ?? ""] else {
            selectedDelta = false
            return full.withoutNativeDeltas()
        }
        selectedDelta = true
        var properties = full.propertiesDictionary
        var enclosure = delta.propertiesDictionary["enclosure"] as? [String: String] ?? [:]
        enclosure.removeValue(forKey: "sparkle:deltaFrom")
        properties["enclosure"] = enclosure
        properties.removeValue(forKey: "sparkle:deltas")
        return UpdateAppcast.item(properties)
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        return localFeed?.absoluteString
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        return false
    }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool {
        return false
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        if let localArchive {
            request.url = localArchive
        } else if let domain = feedDomain, let environment = item.environment, let fileName = item.fileName {
            request.url = URL(string: "https://\(domain)/\(environment)/\(fileName)")
        }
    }

    func fetchArchive(_ item: SUAppcastItem, completion: @escaping (Result<URL, Error>) -> Void) {
        completion(.success(item.fileURL!))
    }

    func storeArchive(_ source: URL, item: SUAppcastItem) throws -> URL {
        guard let directory = workDirectory else {
            throw UpdateAppcast.failure(.downloadError, "No update directory")
        }
        let target = directory.appendingPathComponent(UpdateArchitecture.archiveName(item) ?? "Telegram.app.zip")
        try FileManager.default.moveItem(at: source, to: target)
        return target
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        cancelDownload = cancellation
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        updateItem = appcastItem
        guard confirmedByUser || !AppUpdater.installNeedsAuthorization else {
            if isStaging {
                reply(.dismiss)
                AppUpdater.drop(self, failed: false)
                return
            }
            phase = .confirming({ [weak self] in
                self?.proceed(with: appcastItem, state: state, reply: reply)
            })
            updateSharedState { $0.withUpdatedLoadingState(.readyToInstall(appcastItem)) }
            return
        }
        proceed(with: appcastItem, state: state, reply: reply)
    }

    private func proceed(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        switch state.stage {
        case .notDownloaded:
            fetchArchive(item) { [weak self] result in
                guard let self, !self.isAborted else {
                    reply(.dismiss)
                    return
                }
                switch result {
                case let .success(url):
                    if url.isFileURL {
                        self.localArchive = url
                    }
                    reply(.install)
                case let .failure(error):
                    reply(.dismiss)
                    self.abortUpdateWithError(error)
                }
            }
        case .downloaded:
            reply(.install)
        default:
            showReady(toInstallAndRelaunch: reply)
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        if isStaging {
            AppUpdater.drop(self, failed: false)
        } else {
            updateSharedState { $0.withUpdatedLoadingState(.uptodate) }
        }
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancelDownload = cancellation
        received = 0
        expected = updateItem.contentLength
        publishProgress()
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        expected = length
        publishProgress()
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        publishProgress()
    }

    private func publishProgress() {
        guard localArchive == nil, let item = updateItem else {
            return
        }
        updateSharedState { $0.withUpdatedLoadingState(.loading(item: item, current: Int(received), total: Int(expected))) }
    }

    func showDownloadDidStartExtractingUpdate() {
        removeWorkDirectory()
        cancelDownload = nil
        updateSharedState { $0.withUpdatedLoadingState(.unarchiving(self.updateItem)) }
    }

    func showExtractionReceivedProgress(_ progress: Double) {
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        phase = .ready(reply)
        if confirmedByUser {
            install(withToolAndRelaunch: true)
        } else if isStaging {
            AppUpdater.promote(self)
        } else {
            updateSharedState { $0.withUpdatedLoadingState(.readyToInstall(self.updateItem)) }
        }
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        phase = .handedOff(retry: terminated ? nil : retryTerminatingApplication)
        completeTermination()
        updateSharedState { $0.withUpdatedLoadingState(.installing) }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        AppUpdater.removeDownloads(createdBefore: Date(), keepingNewest: false)
    }

    func showUpdateInFocus() {
    }

    func dismissUpdateInstallation() {
    }

    func downloadUpdate() {
        sparkleUpdater?.checkForUpdates()
    }

    func install(withToolAndRelaunch relaunch: Bool) {
        if case let .confirming(proceed) = phase {
            phase = .checking
            confirmedByUser = true
            updateSharedState { $0.withUpdatedLoadingState(.loading(item: self.updateItem, current: 0, total: 0)) }
            proceed()
            return
        }
        if isCurrentDriver {
            AppUpdater.cancelStaged()
        }
        if let sparkleUpdater {
            UpdateAppcast.setRelaunch(relaunch, for: sparkleUpdater)
        }
        switch phase {
        case let .ready(reply):
            phase = .installing
            updateSharedState { $0.withUpdatedLoadingState(.installing) }
            reply(.install)
        case let .handedOff(retry):
            retry?()
        default:
            break
        }
    }

    func installAtTermination(completion: @escaping () -> Void) -> Bool {
        switch phase {
        case .confirming, .handedOff, .aborted:
            return false
        default:
            break
        }
        if terminationCompletion != nil {
            return true
        }
        terminationCompletion = completion
        let timeout = DispatchWorkItem { [weak self] in
            self?.abortUpdateWithError(UpdateAppcast.failure(.installationError, "The update installer did not acknowledge installation"))
        }
        terminationTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
        if case .ready = phase {
            install(withToolAndRelaunch: false)
        }
        return true
    }

    private func completeTermination() {
        terminationTimeout?.cancel()
        terminationTimeout = nil
        let completion = terminationCompletion
        terminationCompletion = nil
        if let completion {
            DispatchQueue.main.async(execute: completion)
        }
    }

    func abortUpdate() {
        completeTermination()
        var reply: ((SPUUserUpdateChoice) -> Void)?
        if case let .ready(pending) = phase {
            reply = pending
        }
        phase = .aborted
        feedTask?.cancel()
        feedTask = nil
        let cancel = cancelDownload
        cancelDownload = nil
        cancel?()
        reply?(.skip)
        sparkleUpdater = nil
        removeWorkDirectory()
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        guard updater === sparkleUpdater, !isAborted, (error as NSError).code != Int(SUError.noUpdateError.rawValue) else {
            return
        }
        abortUpdateWithError(error)
    }

    func abortUpdateWithError(_ error: Error) {
        guard !isAborted else {
            return
        }
        confirmedByUser = false
        let version = updateItem?.versionString
        abortUpdate()
        if let version, UpdateArchitecture.retriesWithUniversal(error), selectedDelta || archVariants[version] != nil {
            let fallback: UpdateArchitecture.Fallback = selectedDelta ? .fullArchive : archVariants[version] == UpdateArchitecture.arm64XzVariant ? .plainArchive : .universal
            if UpdateArchitecture.fallBack(version: version, to: fallback), !isStaging, let url = feedURL, let host = feedHost {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isCurrentDriver else {
                        return
                    }
                    self.sparkleUpdater = nil
                    self.checkForUpdates(at: url, host: host, domain: self.feedDomain)
                }
                return
            }
        }
        if isStaging {
            AppUpdater.drop(self, failed: true)
        } else {
            updateSharedState { $0.withUpdatedLoadingState(.failed(error as NSError)) }
            if isCurrentDriver {
                trySwitchUpdaterBetweenSources()
            }
        }
    }
}
#endif
