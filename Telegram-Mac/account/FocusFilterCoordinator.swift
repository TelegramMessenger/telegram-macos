import Foundation
import OSLog
import FocusFilterCore
import FocusFilterInfrastructure
import PlatformMac
import SwiftSignalKit
import TelegramContext
import ApiCredentials

final class FocusFilterCoordinator: FocusFilterPolicySource {
    private let queue = Queue(name: "FocusFilterCatalog", qos: .utility)
    private let policyQueue = Queue(name: "FocusFilterPolicy")
    private let accountsDisposable = MetaDisposable()
    private let logger = OSLog(subsystem: "org.telegram.macos", category: "FocusFilters")
    private let makeRepository: () throws -> any FocusFilterRepository
    private let catalogPublished: (Set<Int64>) -> Void
    private let currentPolicy = Atomic(value: FocusFilterPolicy(isNotificationFilteringUnavailable: true))
    private let policies = ValuePromise(FocusFilterPolicy(isNotificationFilteringUnavailable: true))
    private var repository: (any FocusFilterRepository)?
    private var observation: (any FocusFilterObservation)?
    private var activeAccountIds: Set<Int64>?
    private var accounts: [Int64: FocusAccountCatalogContext] = [:]
    private var retryTimer: SwiftSignalKit.Timer?
    private var retryDelay: Double = 1

    init(sharedContext: SharedAccountContext, makeRepository: @escaping () throws -> any FocusFilterRepository, catalogPublished: @escaping (Set<Int64>) -> Void) {
        self.makeRepository = makeRepository
        self.catalogPublished = catalogPublished
        self.publishCatalog()
        self.accountsDisposable.set((combineLatest(sharedContext.activeAccounts, sharedContext.activeAccountsWithInfo)
        |> deliverOn(queue)).start(next: { [weak self] active, infos in
            guard let self else { return }
            let activeAccounts = Dictionary(uniqueKeysWithValues: active.accounts.map { ($0.0.int64, $0.1) })
            let activeIds = Set(activeAccounts.keys)
            if let previous = self.activeAccountIds, !previous.isSubset(of: activeIds) {
                self.cancelRetry()
            }
            self.activeAccountIds = activeIds
            self.accounts = self.accounts.filter { activeAccounts[$0.key] === $0.value.account }
            for info in infos.accounts {
                let id = info.account.id.int64
                guard activeAccounts[id] === info.account else { continue }
                if let current = self.accounts[id] {
                    current.title = focusCatalogTitle(info.peer)
                } else {
                    self.accounts[id] = FocusAccountCatalogContext(account: info.account, title: focusCatalogTitle(info.peer), queue: self.queue, updated: { [weak self] in
                        self?.publishCatalog()
                    })
                }
            }
            self.publishCatalog()
        }))
    }

    var policy: FocusFilterPolicy {
        currentPolicy.with { $0 }
    }

    func observe(_ observer: @escaping (FocusFilterPolicy) -> Void) -> any FocusFilterObservation {
        let disposable = MetaDisposable()
        policyQueue.sync { disposable.set(policies.get().start(next: observer)) }
        return FocusFilterObservationToken { disposable.dispose() }
    }

    func refresh() {
        queue.async { [weak self] in
            guard let self else { return }
            self.repository?.reload()
            if self.retryTimer != nil {
                self.cancelRetry()
                self.publishCatalog()
            }
        }
    }

    private func connectedRepository() throws -> any FocusFilterRepository {
        if let repository { return repository }
        let repository = try makeRepository()
        self.repository = repository
        observation = repository.observe { [currentPolicy, policyQueue, policies] policy in
            _ = currentPolicy.swap(policy)
            policyQueue.justDispatch { policies.set(policy) }
        }
        return repository
    }

    private func catalogToPublish(activeIds: Set<Int64>, repository: any FocusFilterRepository) -> FocusFilterCatalog? {
        var snapshots: [Int64: FocusFilterCatalog] = [:]
        for (id, context) in accounts {
            guard var snapshot = context.catalog else { continue }
            snapshot.accounts = [FocusCatalogAccount(id: id, title: context.title, telegramUserId: context.account.peerId.id._internalGetInt64Value())]
            snapshots[id] = snapshot
        }
        let pendingIds = activeIds.subtracting(snapshots.keys)
        if !pendingIds.isEmpty {
            let policy = repository.policy
            let previous = policy.catalog
            let missingFolderMembership = policy.configuration.folderIds.contains {
                pendingIds.contains($0.accountId) && policy.configuration.accountIds.contains($0.accountId)
            }
            if policy.isNotificationFilteringUnavailable && missingFolderMembership { return nil }
            if snapshots.isEmpty && previous.accounts.isEmpty { return nil }
            for account in previous.accounts where pendingIds.contains(account.id) {
                snapshots[account.id] = FocusFilterCatalog(accounts: [account])
            }
            for chat in previous.chats where pendingIds.contains(chat.id.accountId) {
                snapshots[chat.id.accountId]?.chats.append(chat)
            }
            for folder in previous.folders where pendingIds.contains(folder.id.accountId) {
                snapshots[folder.id.accountId]?.folders.append(folder)
            }
        }
        let ordered = activeIds.sorted().compactMap { snapshots[$0] }
        return FocusFilterCatalog(accounts: ordered.flatMap(\.accounts), chats: ordered.flatMap(\.chats), folders: ordered.flatMap(\.folders))
    }

    private func publishCatalog() {
        guard retryTimer == nil else { return }
        let readyIds = Set(accounts.compactMap { $0.value.catalog == nil ? nil : $0.key })
        if readyIds != activeAccountIds {
            catalogPublished([])
        }
        do {
            let repository = try connectedRepository()
            guard let activeAccountIds, let catalog = catalogToPublish(activeIds: activeAccountIds, repository: repository) else { return }
            try repository.updateCatalog(catalog)
            if readyIds == activeAccountIds {
                catalogPublished(readyIds)
            }
            retryDelay = 1
        } catch {
            catalogPublished([])
            os_log("Unable to prepare Focus filter catalog: %{private}@", log: logger, type: .error, error.localizedDescription)
            scheduleRetry()
        }
    }

    private func cancelRetry() {
        retryTimer?.invalidate()
        retryTimer = nil
    }

    private func scheduleRetry() {
        let timer = SwiftSignalKit.Timer(timeout: retryDelay, repeat: false, completion: { [weak self] elapsed in
            guard let self, self.retryTimer === elapsed else { return }
            self.retryTimer = nil
            self.publishCatalog()
        }, queue: queue)
        retryDelay = min(60, retryDelay * 2)
        retryTimer = timer
        timer.start()
    }

    deinit {
        accountsDisposable.dispose()
        observation?.invalidate()
        retryTimer?.invalidate()
    }
}

final class FocusFilterSession {
    let publishedAccounts = ValuePromise<Set<Int64>?>(nil, ignoreRepeated: true)
    private let log = OSLog(subsystem: "org.telegram.macos", category: "FocusFilters")
    private var coordinator: FocusFilterCoordinator?
    private var access: FocusCatalogAccessSession?
    private var unlocked = false
    private var retry: DispatchWorkItem?
    private var stopped = false

    var notificationsUnavailable: Bool { coordinator?.policy.isNotificationFilteringUnavailable == true }

    private static func location() throws -> FocusFilterStorageLocation {
        try .resolve(appGroupIdentifier: ApiEnvironment.group, buildSource: Configuration.value(for: .source))
    }

    func start(_ context: SharedAccountContext) -> any FocusFilterPolicySource {
        guard #available(macOS 13.0, *), ApiEnvironment.isolatedTestProfile == nil else { return InactiveFocusFilterPolicySource() }
        let coordinator = FocusFilterCoordinator(sharedContext: context, makeRepository: { [log] in
            FocusFilterStore(location: try Self.location(), onReadFailure: { error in
                os_log("Unable to read Focus filter state: %{private}@", log: log, type: .error, error.localizedDescription)
            })
        }, catalogPublished: { [publishedAccounts] in publishedAccounts.set($0) })
        self.coordinator = coordinator
        return coordinator
    }

    func refresh() {
        coordinator?.refresh()
        if access != nil || retry != nil { updateAccess(unlocked) }
    }

    func updateAccess(_ isUnlocked: Bool) {
        guard #available(macOS 13.0, *), ApiEnvironment.isolatedTestProfile == nil, !stopped else { return }
        unlocked = isUnlocked
        do {
            if access == nil {
                access = try FocusCatalogAccessSession(location: Self.location(), applicationBundleURL: Bundle.main.bundleURL)
            }
            // Deny immediately and retry if macOS cannot confirm the active session yet.
            let permit = isUnlocked && MacPlatform.hasActiveConsoleSession
            if try access?.update(isUnlocked: permit) == true, permit == isUnlocked {
                retry?.cancel()
                retry = nil
                return
            }
        } catch {
            if retry == nil {
                os_log("Unable to update Focus catalog access: %{private}@", log: log, type: .error, error.localizedDescription)
            }
        }
        guard retry == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retry = nil
            self.updateAccess(self.unlocked)
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    func stop() {
        stopped = true
        retry?.cancel()
        try? access?.update(isUnlocked: false)
        access = nil
    }
}
