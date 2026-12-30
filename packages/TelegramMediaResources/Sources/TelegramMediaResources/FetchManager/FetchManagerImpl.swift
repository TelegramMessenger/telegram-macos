import Foundation
import TelegramCore
import SwiftSignalKit

public struct FetchManagerLocationEntryId: Hashable {
    public let location: FetchManagerLocation
    public let resourceId: EngineRawMediaResourceId
    public let locationKey: FetchManagerLocationKey
}

private final class FetchManagerLocationEntry {
    let id: FetchManagerLocationEntryId
    let episode: Int32
    let mediaReference: AnyMediaReference?
    let resourceReference: MediaResourceReference
    let statsCategory: MediaResourceStatsCategory
    
    var userInitiated: Bool = false
    let references = Bag<FetchManagerPriority>()
    let ranges = Bag<IndexSet>()
    var elevatedPriorityReferenceCount: Int32 = 0
    var userInitiatedPriority: Int32?
    var isPaused: Bool = false
    
    var combinedRanges: IndexSet {
        if userInitiated { return IndexSet(integersIn: 0 ..< Int(Int32.max)) }
        return ranges.copyItems().reduce(into: IndexSet()) { $0.formUnion($1) }
    }

    var priorityKey: FetchManagerPriorityKey? {
        guard userInitiated || !references.isEmpty else { return nil }
        return FetchManagerPriorityKey(locationKey: self.id.locationKey, hasElevatedPriority: self.elevatedPriorityReferenceCount > 0, userInitiatedPriority: self.userInitiatedPriority, topReference: self.references.copyItems().max())
    }

    init(id: FetchManagerLocationEntryId, episode: Int32, mediaReference: AnyMediaReference?, resourceReference: MediaResourceReference, statsCategory: MediaResourceStatsCategory) {
        (self.id, self.episode, self.statsCategory) = (id, episode, statsCategory)
        (self.mediaReference, self.resourceReference) = (mediaReference, resourceReference)
    }
}

func fetchUserLocation(_ location: FetchManagerLocation) -> MediaResourceUserLocation {
    switch location {
    case let .chat(peerId): return .peer(peerId)
    }
}

func fetchUserContentType(_ statsCategory: MediaResourceStatsCategory) -> MediaResourceUserContentType {
    switch statsCategory {
    case .image: return .image
    case .video: return .video
    case .file: return .file
    case .audio: return .audio
    default: return .other
    }
}

private final class FetchManagerActiveContext {
    var ranges = IndexSet()
    var disposable: Disposable?
}

struct FetchManagerStatus: Equatable {
    let resourceStatus: EngineMediaResourceStatus
    let hasEntry: Bool, isPaused: Bool

    func mediaResourceStatus(reportExternalFetches: Bool) -> EngineMediaResourceStatus {
        switch resourceStatus {
        case .Local: return .Local
        case .Paused where reportExternalFetches, .Fetching where reportExternalFetches: return resourceStatus
        case let .Remote(progress), let .Paused(progress):
            return entryStatus(isActive: false, progress: progress)
        case let .Fetching(isActive, progress):
            return entryStatus(isActive: isActive, progress: progress)
        }
    }

    private func entryStatus(isActive: Bool, progress: Float) -> EngineMediaResourceStatus {
        guard hasEntry else { return .Remote(progress: progress) }
        return isPaused ? .Paused(progress: progress) : .Fetching(isActive: isActive, progress: progress)
    }
}

private final class FetchManagerStatusContext {
    private let observation = MetaDisposable()
    private var fileStatus: Signal<EngineMediaResourceStatus, NoError>?
    private var originalStatus: EngineMediaResourceStatus?
    var subscribers = Bag<(FetchManagerStatus) -> Void>()

    private(set) var hasEntry = false
    private var isPaused = false

    var isEmpty: Bool { !self.hasEntry && self.subscribers.isEmpty }

    var combinedStatus: FetchManagerStatus? { originalStatus.map { .init(resourceStatus: $0, hasEntry: hasEntry, isPaused: isPaused) } }

    func follow(_ fileStatus: Signal<EngineMediaResourceStatus, NoError>) {
        guard self.fileStatus == nil || self.originalStatus == .Local else { return }
        self.fileStatus = fileStatus
        self.observation.set((fileStatus |> deliverOnMainQueue).start(next: { [weak self] status in
            self?.update { $0.originalStatus = status }
        }))
    }

    func filesRemoved() { self.fileStatus.map(self.follow) }

    func dispose() { self.observation.dispose() }

    func updateEntry(_ entry: FetchManagerLocationEntry?, isCompleted: Bool = false) {
        if isCompleted { self.observation.set(nil) }
        self.update {
            if isCompleted { $0.originalStatus = .Local }
            $0.hasEntry = entry != nil
            $0.isPaused = entry?.isPaused ?? false
        }
    }

    private func update(_ change: (FetchManagerStatusContext) -> Void) {
        let previousStatus = self.combinedStatus
        change(self)
        if let status = self.combinedStatus, status != previousStatus { self.subscribers.copyItems().forEach { $0(status) } }
    }
}

private final class FetchManagerCategoryContext {
    private let mediaBox: EngineRawMediaBox
    private let storeManager: DownloadedMediaStoreManager?
    private let addRecentDownload: ((RecentDownloadItem) -> Signal<Never, NoError>)?
    private let entryFinished: (FetchManagerLocationEntryId, _ isCompleted: Bool) -> Void
    private let activeEntriesUpdated: () -> Void
    
    private var topEntryIdAndPriority: (FetchManagerLocationEntryId, FetchManagerPriorityKey)?
    private var entries: [FetchManagerLocationEntryId: FetchManagerLocationEntry] = [:]
    
    private var activeContexts: [FetchManagerLocationEntryId: FetchManagerActiveContext] = [:]
    private var statusContexts: [FetchManagerLocationEntryId: FetchManagerStatusContext] = [:]
    
    init(mediaBox: EngineRawMediaBox, storeManager: DownloadedMediaStoreManager?, addRecentDownload: ((RecentDownloadItem) -> Signal<Never, NoError>)?, entryFinished: @escaping (FetchManagerLocationEntryId, _ isCompleted: Bool) -> Void, activeEntriesUpdated: @escaping () -> Void) {
        (self.mediaBox, self.storeManager, self.addRecentDownload) = (mediaBox, storeManager, addRecentDownload)
        (self.entryFinished, self.activeEntriesUpdated) = (entryFinished, activeEntriesUpdated)
    }
    
    private func fetch(_ entry: FetchManagerLocationEntry, ranges: IndexSet) -> Signal<EngineFetchResourceSourceType, EngineFetchResourceError> {
        let rangeView = ranges.rangeView
        let isWholeFile = rangeView.first == 0 ..< Int(Int32.max) && rangeView.count == 1
        let parsedRanges: [(Range<Int64>, EngineMediaBoxFetchPriority)]? = isWholeFile ? nil : rangeView.map { (Int64($0.lowerBound) ..< Int64($0.upperBound), .default) }
        return fetchedMediaResource(mediaBox: mediaBox, userLocation: fetchUserLocation(entry.id.location), userContentType: fetchUserContentType(entry.statsCategory), reference: entry.resourceReference, ranges: parsedRanges, statsCategory: entry.statsCategory, reportResultStatus: true, continueInBackground: entry.userInitiated)
        |> mapToSignal { [storeManager, addRecentDownload] type -> Signal<EngineFetchResourceSourceType, EngineFetchResourceError> in
            if filterDownloadStatsEntry(entry: entry), case let .message(message, _) = entry.mediaReference, let messageId = message.id, case .remote = type, let addRecentDownload = addRecentDownload {
                let _ = addRecentDownload(RecentDownloadItem(messageId: messageId, resourceId: entry.resourceReference.resource.id.stringRepresentation, timestamp: Int32(Date().timeIntervalSince1970), isSeen: false)).start()
            }
            
            if let storeManager, let mediaReference = entry.mediaReference, case .remote = type {
                return storeDownloadedMedia(storeManager: storeManager, media: mediaReference)
                |> castError(EngineFetchResourceError.self)
                |> mapToSignal { _ -> Signal<EngineFetchResourceSourceType, EngineFetchResourceError> in
                }
                |> then(.single(type))
            }
            return .single(type)
        }
    }
    
    private func start(_ entry: FetchManagerLocationEntry, ranges: IndexSet, in activeContext: FetchManagerActiveContext) {
        let id = entry.id, entryFinished = self.entryFinished
        activeContext.ranges = ranges
        activeContext.disposable = (fetch(entry, ranges: ranges) |> deliverOnMainQueue).start(next: { _ in entryFinished(id, true) }, error: { _ in entryFinished(id, false) })
    }

    func getActiveEntries() -> [FetchManagerLocationEntry] { Array(self.entries.values) }
    
    func withEntry(id: FetchManagerLocationEntryId, takeNew: (() -> (AnyMediaReference?, MediaResourceReference, MediaResourceStatsCategory, Int32))?, _ f: (FetchManagerLocationEntry) -> Void) {
        let previous = entries[id]?.priorityKey
        if entries[id] == nil, let takeNew {
            let (media, resource, stats, episode) = takeNew()
            entries[id] = FetchManagerLocationEntry(id: id, episode: episode, mediaReference: media, resourceReference: resource, statsCategory: stats)
        }
        guard let entry = entries[id] else { return }
        f(entry)
        let updated = entry.priorityKey
        if previous != updated {
            topEntryIdAndPriority = fetchTopEntry(afterUpdating: entry.id, priority: updated, isPaused: entry.isPaused, currentTop: topEntryIdAndPriority)
            if updated == nil { entries[id] = nil }
        }
        maybeFindAndActivateNewTopEntry()
        if previous != nil && updated == nil {
            for key in activeContexts.keys where entries[key] == nil { stop(key) }
        }
        if let active = activeContexts[id] {
            let ranges = entry.combinedRanges
            if active.disposable == nil || active.ranges != ranges {
                active.disposable?.dispose()
                start(entry, ranges: ranges, in: active)
            }
        }
        statusContexts[id]?.updateEntry(entries[id])
        activeEntriesUpdated()
    }

    func maybeFindAndActivateNewTopEntry() {
        if self.topEntryIdAndPriority == nil && !self.entries.isEmpty {
            self.topEntryIdAndPriority = self.entries.values.filter { !$0.isPaused }
                .compactMap { entry in entry.priorityKey.map { (entry.id, $0) } }
                .min { $0.1 < $1.1 }
        }
        
        guard let topEntryId = self.topEntryIdAndPriority?.0 else { return }
        guard let entry = self.entries[topEntryId] else { return assertionFailure() }
        let ranges = entry.combinedRanges
        let current = self.activeContexts[topEntryId]
        if let current, current.ranges == ranges { return }
        let activeContext = current ?? FetchManagerActiveContext()
        self.activeContexts[topEntryId] = activeContext
        activeContext.ranges = ranges
        activeContext.disposable?.dispose()
        if ranges.rangeView.first == 0 ..< 2 * 1024 * 1024, ranges.rangeView.count == 2 {
            self.entryFinished(topEntryId, true)
        } else if !ranges.isEmpty {
            self.start(entry, ranges: ranges, in: activeContext)
        }
    }
    
    func entryIds(resourceId: String) -> [FetchManagerLocationEntryId] {
        let ids = self.entries.keys.filter { $0.resourceId.stringRepresentation == resourceId }
        let topId = self.topEntryIdAndPriority?.0
        return ids.filter { $0 != topId } + ids.filter { $0 == topId }
    }
    
    private func resolvedEntryId(_ id: FetchManagerLocationEntryId) -> FetchManagerLocationEntryId {
        if self.entries[id] != nil { return id }
        return self.entries.keys.first { $0.resourceId == id.resourceId } ?? id
    }

    private func stop(_ id: FetchManagerLocationEntryId) {
        self.activeContexts.removeValue(forKey: id)?.disposable?.dispose()
        if self.topEntryIdAndPriority?.0 == id { self.topEntryIdAndPriority = nil }
    }

    func cancelEntry(_ entryId: FetchManagerLocationEntryId, isCompleted: Bool) {
        let id = self.resolvedEntryId(entryId)
        if self.entries.removeValue(forKey: id) != nil, let statusContext = self.statusContexts[id], statusContext.hasEntry {
            statusContext.updateEntry(nil, isCompleted: isCompleted)
        }
        
        self.stop(id)
        self.maybeFindAndActivateNewTopEntry()
        
        self.activeEntriesUpdated()
    }
    
    func toggleEntryPaused(_ entryId: FetchManagerLocationEntryId, isPaused: Bool) -> Bool {
        let id = self.resolvedEntryId(entryId)
        guard let entry = entries[id] else { return false }
        guard entry.isPaused != isPaused else { return isPaused }
        entry.isPaused = isPaused
        if isPaused { stop(id) }
        statusContexts[id]?.updateEntry(entry)
        maybeFindAndActivateNewTopEntry()
        activeEntriesUpdated()
        return isPaused
    }

    func withFetchStatusContext(_ id: FetchManagerLocationEntryId, _ f: (FetchManagerStatusContext) -> Void) {
        let context = statusContexts[id] ?? FetchManagerStatusContext()
        if statusContexts[id] == nil {
            statusContexts[id] = context
            context.updateEntry(entries[id])
        }
        f(context)
        if context.isEmpty { context.dispose(); statusContexts[id] = nil }
    }

    func filesRemoved() { self.statusContexts.values.forEach { $0.filesRemoved() } }
    
    var isEmpty: Bool {
        return self.entries.isEmpty && self.activeContexts.isEmpty && self.statusContexts.isEmpty
    }
}

public struct FetchManagerEntrySummary: Equatable {
    public let id: FetchManagerLocationEntryId
    public let mediaReference: AnyMediaReference?
    public let resourceReference: MediaResourceReference
    public let priority: FetchManagerPriorityKey
    public let isPaused: Bool
}

private extension FetchManagerEntrySummary {
    init?(entry: FetchManagerLocationEntry) {
        guard let priority = entry.priorityKey else { return nil }
        self.init(id: entry.id, mediaReference: entry.mediaReference, resourceReference: entry.resourceReference, priority: priority, isPaused: entry.isPaused)
    }
}

private func filterDownloadStatsEntry(entry: FetchManagerLocationEntry) -> Bool {
    guard entry.userInitiated, case let .message(_, file as TelegramMediaFile) = entry.mediaReference else { return false }
    return !(file.isVideo && file.isAnimated) && !file.isSticker && !file.isVoice
}

public final class FetchManagerImpl: FetchManager {
    public let queue = Queue.mainQueue()
    private let mediaBox: EngineRawMediaBox
    private let storeManager: DownloadedMediaStoreManager?
    private let addRecentDownload: ((RecentDownloadItem) -> Signal<Never, NoError>)?
    private var nextEpisodeId: Int32 = 0, nextUserInitiatedIndex: Int32 = 0
    
    private var categoryContexts: [FetchManagerCategory: FetchManagerCategoryContext] = [:]
    private let removals = MetaDisposable()
    
    private let entriesSummaryValue = ValuePromise<[FetchManagerEntrySummary]>([], ignoreRepeated: true)
    public var entriesSummary: Signal<[FetchManagerEntrySummary], NoError> { self.entriesSummaryValue.get() }
    
    public init(mediaBox: EngineRawMediaBox, storeManager: DownloadedMediaStoreManager?, addRecentDownload: ((RecentDownloadItem) -> Signal<Never, NoError>)? = nil) {
        (self.mediaBox, self.storeManager, self.addRecentDownload) = (mediaBox, storeManager, addRecentDownload)
        self.removals.set((mediaBox.didRemoveResources |> deliverOnMainQueue).start(next: { [weak self] in
            self?.categoryContexts.values.forEach { $0.filesRemoved() }
        }))
    }

    public convenience init(engine: TelegramEngine, storeManager: DownloadedMediaStoreManager?) {
        self.init(mediaBox: engine.account.postbox.mediaBox, storeManager: storeManager, addRecentDownload: { engine.resources.addRecentDownloadItem($0) })
    }

    deinit { self.removals.dispose() }

    private func takeNext(_ counter: ReferenceWritableKeyPath<FetchManagerImpl, Int32>) -> Int32 {
        defer { self[keyPath: counter] += 1 }
        return self[keyPath: counter]
    }
    
    private func withCategoryContext(_ key: FetchManagerCategory, _ f: (FetchManagerCategoryContext) -> Void) {
        assert(self.queue.isCurrent())
        let queue = self.queue
        let context = categoryContexts[key] ?? FetchManagerCategoryContext(mediaBox: mediaBox, storeManager: storeManager, addRecentDownload: addRecentDownload, entryFinished: { [weak self] id, completed in
            queue.async { self?.withCategoryContext(key) { $0.cancelEntry(id, isCompleted: completed) } }
        }, activeEntriesUpdated: { [weak self] in
            queue.async {
                guard let self else { return }
                let downloads = self.categoryContexts.values.flatMap { $0.getActiveEntries() }.filter(filterDownloadStatsEntry)
                self.entriesSummaryValue.set(downloads.compactMap(FetchManagerEntrySummary.init(entry:)).sorted { $0.priority < $1.priority })
            }
        })
        categoryContexts[key] = context
        f(context)
        if context.isEmpty { categoryContexts[key] = nil }
    }
    
    public func interactivelyFetched(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, mediaReference: AnyMediaReference?, resourceReference: MediaResourceReference, ranges: IndexSet, statsCategory: MediaResourceStatsCategory, elevatedPriority: Bool, userInitiated: Bool, priority: FetchManagerPriority = .userInitiated) -> Signal<Void, NoError> {
        let queue = self.queue
        let id = FetchManagerLocationEntryId(location: location, resourceId: resourceReference.resource.id, locationKey: locationKey)
        return Signal { [weak self] subscriber in
            guard let self else { return EmptyDisposable }
            var assigned: (episode: Int32, reference: Int, range: Int)?
            self.withCategoryContext(category) { context in
                context.withEntry(id: id, takeNew: { (mediaReference, resourceReference, statsCategory, self.takeNext(\.nextEpisodeId)) }) { entry in
                    if userInitiated && !entry.isPaused { entry.userInitiatedPriority = self.takeNext(\.nextUserInitiatedIndex) }
                    if userInitiated { entry.userInitiated = true }
                    if elevatedPriority { entry.elevatedPriorityReferenceCount += 1 }
                    entry.isPaused = false
                    assigned = (entry.episode, entry.references.add(priority), entry.ranges.add(ranges))
                }
            }
            assert(assigned != nil)

            return ActionDisposable { [weak self] in
                queue.async {
                    self?.withCategoryContext(category) { context in
                        context.withEntry(id: id, takeNew: nil) { entry in
                            guard let assigned, entry.episode == assigned.episode else { return }
                            let previousCounts = (entry.references.copyItems().count, entry.ranges.copyItems().count)
                            entry.references.remove(assigned.reference)
                            entry.ranges.remove(assigned.range)
                            assert(entry.references.copyItems().count < previousCounts.0 && entry.ranges.copyItems().count < previousCounts.1)
                            if elevatedPriority {
                                entry.elevatedPriorityReferenceCount -= 1
                                assert(entry.elevatedPriorityReferenceCount >= 0)
                            }
                        }
                    }
                }
            }
        } |> runOn(self.queue)
    }
    
    public func cancelInteractiveFetches(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource) {
        self.cancelInteractiveFetches(resourceId: resource.id.stringRepresentation)
    }
    
    public func cancelInteractiveFetches(resourceId: String) {
        self.queue.async {
            for (category, categoryContext) in self.categoryContexts {
                categoryContext.entryIds(resourceId: resourceId).forEach { categoryContext.cancelEntry($0, isCompleted: false) }
                if categoryContext.isEmpty { self.categoryContexts.removeValue(forKey: category) }
            }
            
            self.mediaBox.cancelInteractiveResourceFetch(resourceId: EngineRawMediaResourceId(resourceId))
        }
    }
    
    public func toggleInteractiveFetchPaused(resourceId: String, isPaused: Bool) {
        self.queue.async {
            for context in self.categoryContexts.values {
                for id in context.entryIds(resourceId: resourceId) where context.toggleEntryPaused(id, isPaused: isPaused) {
                    self.mediaBox.cancelInteractiveResourceFetch(resourceId: EngineRawMediaResourceId(resourceId))
                }
            }
        }
    }
    
    public func fetchStatus(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource) -> Signal<EngineMediaResourceStatus, NoError> {
        return self.fetchStatus(category: category, location: location, locationKey: locationKey, resource: resource, reportExternalFetches: true)
    }

    public func fetchStatus(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource, reportExternalFetches: Bool) -> Signal<EngineMediaResourceStatus, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            guard let self else { return EmptyDisposable }
            let entryId = FetchManagerLocationEntryId(location: location, resourceId: resource.id, locationKey: locationKey)
            var assignedIndex: Int?
            self.withCategoryContext(category) { context in
                context.withFetchStatusContext(entryId) { statusContext in
                    let notify: (FetchManagerStatus) -> Void = { subscriber.putNext($0.mediaResourceStatus(reportExternalFetches: reportExternalFetches)) }
                    assignedIndex = statusContext.subscribers.add(notify)
                    if let status = statusContext.combinedStatus { notify(status) }
                    statusContext.follow(self.mediaBox.resourceStatus(resource))
                }
            }
            return ActionDisposable { [weak self] in
                queue.async {
                    self?.withCategoryContext(category) { context in
                        context.withFetchStatusContext(entryId) { statusContext in
                            if let assignedIndex { statusContext.subscribers.remove(assignedIndex) }
                        }
                    }
                }
            }
        } |> runOn(queue)
    }
}
