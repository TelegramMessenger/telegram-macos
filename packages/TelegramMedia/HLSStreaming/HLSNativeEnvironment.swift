import Foundation
import SwiftSignalKit
import TelegramCore
import RangeSet
import HLSPlayback

public protocol HLSNativePartMaker: AnyObject {
    func makePart(level: Int, request: HLSAppendRequest, completion: @escaping (HLSAppendOutcome) -> Void)
    func remove(keys: [HLSSegmentKey])
}

public final class HLSNativeEnvironment: HLSPlaybackEnvironment {
    private final class Cancellable: HLSCancellable {
        private var action: (() -> Void)?

        init(_ action: @escaping () -> Void) {
            self.action = action
        }

        func cancel() {
            let action = self.action
            self.action = nil
            action?()
        }
    }

    private final class Waiter {
        let range: Range<Int64>
        let missingAtStart: RangeSet<Int64>
        let missingBytes: Int64
        let progress: (Int64) -> Void
        let completion: (HLSLoadOutcome) -> Void
        let isSampleable: Bool
        var reportedBytes: Int64 = 0
        var fetch: Disposable?

        init(range: Range<Int64>, missingAtStart: RangeSet<Int64>, missingBytes: Int64, isSampleable: Bool, progress: @escaping (Int64) -> Void, completion: @escaping (HLSLoadOutcome) -> Void) {
            self.range = range
            self.missingAtStart = missingAtStart
            self.missingBytes = missingBytes
            self.isSampleable = isSampleable
            self.progress = progress
            self.completion = completion
        }
    }

    private final class LevelState {
        var ranges: RangeSet<Int64>?
        var isFetching = false
        var waiters: [Int: Waiter] = [:]
        let rangesDisposable = MetaDisposable()
        let statusDisposable = MetaDisposable()
    }

    private let engine: TelegramEngine
    private let userLocation: MediaResourceUserLocation
    private let files: [HLSNativeQualityFile]
    private let partStore: HLSNativePartMaker
    private let levelStates: [LevelState]
    private var nextWaiterId = 0

    public var onDiskStateKnown: (() -> Void)?

    public var isDiskStateKnown: Bool {
        return self.levelStates.allSatisfy({ $0.ranges != nil })
    }

    public init(engine: TelegramEngine, userLocation: MediaResourceUserLocation, files: [HLSNativeQualityFile], partStore: HLSNativePartMaker) {
        self.engine = engine
        self.userLocation = userLocation
        self.files = files
        self.partStore = partStore
        self.levelStates = files.map { _ in LevelState() }
        assert(files.enumerated().allSatisfy({ $0.offset == $0.element.level }))

        for file in files {
            let level = file.level
            self.subscribeToRanges(level: level)
            self.levelStates[level].statusDisposable.set((engine.resources.status(resource: EngineMediaResource(file.file.media.resource))
            |> deliverOnMainQueue).startStrict(next: { [weak self] status in
                guard let self else {
                    return
                }
                self.levelStates[level].isFetching = if case .Fetching(true, _) = status { true } else { false }
            }))
        }
    }

    deinit {
        for state in self.levelStates {
            state.rangesDisposable.dispose()
            state.statusDisposable.dispose()
            state.waiters.values.forEach { $0.fetch?.dispose() }
        }
    }

    private func subscribeToRanges(level: Int) {
        let file = self.files[level]
        self.levelStates[level].rangesDisposable.set((self.engine.resources.resourceRangesStatus(resource: EngineMediaResource(file.file.media.resource))
        |> deliverOnMainQueue).startStrict(next: { [weak self] ranges in
            self?.rangesUpdated(level: level, ranges: ranges)
        }, completed: { [weak self] in
            guard let self, self.levelStates[level].ranges == nil else {
                return
            }
            Logger.shared.log("HLSNative", "\(file.file.media.fileId.id): ranges status ended without a value level=\(level)")
            self.rangesUpdated(level: level, ranges: RangeSet())
        }))
    }

    public var now: Double {
        return ProcessInfo.processInfo.systemUptime
    }

    public func schedule(after delay: Double, _ action: @escaping () -> Void) -> HLSCancellable {
        var isCancelled = false
        Queue.mainQueue().after(max(0.0, delay), {
            if !isCancelled {
                action()
            }
        })
        return Cancellable { isCancelled = true }
    }

    public func missingBytes(level: Int, range: Range<Int64>) -> Int64 {
        if range.isEmpty {
            return 0
        }
        guard level >= 0 && level < self.levelStates.count, let ranges = self.levelStates[level].ranges else {
            return Int64(range.count)
        }
        return RangeSet(range).subtracting(ranges).ranges.reduce(Int64(0), { $0 + Int64($1.count) })
    }

    public func load(level: Int, range: Range<Int64>, priority: HLSLoadPriority, progress: @escaping (Int64) -> Void, completion: @escaping (HLSLoadOutcome) -> Void) -> HLSCancellable {
        guard level >= 0 && level < self.levelStates.count else {
            DispatchQueue.main.async {
                completion(.failed)
            }
            return Cancellable {}
        }
        let state = self.levelStates[level]
        let missing = RangeSet(range).subtracting(state.ranges ?? RangeSet())
        let missingBytes = missing.ranges.reduce(Int64(0), { $0 + Int64($1.count) })
        let id = self.nextWaiterId
        self.nextWaiterId += 1
        let ownFetchActive = state.waiters.values.contains(where: { $0.fetch != nil })
        let isSampleable = !(state.isFetching && !ownFetchActive)
        let waiter = Waiter(range: range, missingAtStart: missing, missingBytes: missingBytes, isSampleable: isSampleable, progress: progress, completion: completion)
        state.waiters[id] = waiter

        if missingBytes == 0 {
            DispatchQueue.main.async { [weak self] in
                self?.finish(level: level, id: id, outcome: .completed(networkBytes: 0, isSampleable: false))
            }
        } else {
            let file = self.files[level].file
            waiter.fetch = (self.engine.resources.fetch(
                reference: file.resourceReference(file.media.resource),
                userLocation: self.userLocation,
                userContentType: .video,
                range: (range, priority == .playback ? .elevated : .default),
                statsCategory: .video,
                preferBackgroundReferenceRevalidation: true,
                continueInBackground: true
            )
            |> deliverOnMainQueue).startStrict(error: { [weak self] _ in
                self?.finish(level: level, id: id, outcome: .failed)
            }, completed: { [weak self] in
                Queue.mainQueue().after(1.0, {
                    guard let self, let waiter = self.levelStates[level].waiters[id] else {
                        return
                    }
                    if self.missingBytes(level: level, range: waiter.range) > 0 {
                        self.finish(level: level, id: id, outcome: .failed)
                    }
                })
            })
        }

        return Cancellable { [weak self] in
            guard let self, let waiter = self.levelStates[level].waiters.removeValue(forKey: id) else {
                return
            }
            waiter.fetch?.dispose()
        }
    }

    public func append(level: Int, request: HLSAppendRequest, completion: @escaping (HLSAppendOutcome) -> Void) {
        self.partStore.makePart(level: level, request: request, completion: { [weak self] outcome in
            if case .failed = outcome, let self, level >= 0, level < self.levelStates.count {
                self.subscribeToRanges(level: level)
            }
            completion(outcome)
        })
    }

    public func remove(keys: [HLSSegmentKey]) {
        self.partStore.remove(keys: keys)
    }

    private func finish(level: Int, id: Int, outcome: HLSLoadOutcome) {
        guard let waiter = self.levelStates[level].waiters.removeValue(forKey: id) else {
            return
        }
        waiter.fetch?.dispose()
        waiter.completion(outcome)
    }

    private func rangesUpdated(level: Int, ranges: RangeSet<Int64>) {
        let state = self.levelStates[level]
        let wasKnown = self.isDiskStateKnown
        state.ranges = ranges

        for (id, waiter) in state.waiters.sorted(by: { $0.key < $1.key }) {
            if state.waiters[id] == nil || waiter.missingBytes == 0 {
                continue
            }
            let stillMissing = waiter.missingAtStart.subtracting(ranges)
            let stillMissingBytes = stillMissing.ranges.reduce(Int64(0), { $0 + Int64($1.count) })
            let arrived = waiter.missingBytes - stillMissingBytes
            if stillMissingBytes == 0 {
                self.finish(level: level, id: id, outcome: .completed(networkBytes: waiter.missingBytes, isSampleable: waiter.isSampleable))
            } else if arrived > waiter.reportedBytes {
                waiter.reportedBytes = arrived
                waiter.progress(arrived)
            }
        }

        if !wasKnown && self.isDiskStateKnown {
            self.onDiskStateKnown?()
        }
    }
}
