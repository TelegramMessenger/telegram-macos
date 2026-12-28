import Foundation; import PlatformServices
import FoundationUtils
import HiddenSpace
import TelegramCore
import SwiftSignalKit

public protocol HiddenChatsSpaceSlot: AnyObject {
    var index: Int { get }
    var directory: URL { get }
    func readPaddedSealedFile(name: String, label: String) -> Data?
    func writePaddedSealedFile(_ data: Data, name: String, label: String) throws
    func scrubFile(name: String) throws
}

extension HiddenSpaceSlot: HiddenChatsSpaceSlot {}

public final class HiddenChatsEntry {
    public static let shared = HiddenChatsEntry()

    public var enter: ((Account, any HiddenChatsSpaceSlot, PlatformHost) -> Void)?
    public var addChats: ((Account) -> Void)?
    public var deleteCurrentSpace: ((Account) -> Void)?
    public var leave: ((Account) -> Void)?

    private struct EnterTarget {
        let query: String
        weak var account: Account?
        weak var origin: PlatformHost?
    }

    private var store: HiddenSpaceStore?
    private var gate: HiddenSpaceGate?
    private let prepareQueue = DispatchQueue(label: "HiddenChatsEntry.prepare", qos: .utility)
    private let clearedQuery = ValuePromise<String?>(nil, ignoreRepeated: true)
    private var submittedQuery: String?
    private var enterTarget: EnterTarget?
    private let occupiedSlotsValue = Atomic<Set<Int>>(value: [])
    private var slotFileNames: Set<String> = []
    private var slotsReady = false
    private let occupancyDisposable = MetaDisposable()

    private init() {
    }

    public func configure(directory: URL) {
        let store = HiddenSpaceStore(directory: directory)
        self.store = store
        self.gate = HiddenSpaceGate(store: store)
        let queue = self.prepareQueue
        self.prepareQueue.async {
            try? store.prepare()
        }
        guard let accountManager = HiddenChatsStorage.accountManager else {
            return
        }
        let occupiedSlotsValue = self.occupiedSlotsValue
        self.occupancyDisposable.set(HiddenChatsStorage.occupiedSlots(accountManager: accountManager).start(next: { slots in
            _ = occupiedSlotsValue.swap(slots)
        }))
        self.prepareQueue.async { [weak self] in
            if store.usesUniformSlots {
                self?.markSlotsReady(store: store)
                return
            }
            guard let legacy = try? store.legacyOccupiedSlots() else {
                return
            }
            _ = (HiddenChatsStorage.updateOccupiedSlots(accountManager: accountManager, { $0.union(legacy) }) |> deliverOn(Queue(queue: queue))).start(completed: { [weak self] in
                guard (try? store.adoptUniformSlots()) != nil else {
                    return
                }
                self?.markSlotsReady(store: store)
            })
        }
    }

    private func markSlotsReady(store: HiddenSpaceStore) {
        self.slotsReady = true
        try? store.ensureSlotFiles(names: Array(self.slotFileNames).sorted())
        try? store.refreshSlotFiles()
    }

    public var occupiedSlots: Set<Int> {
        return self.occupiedSlotsValue.with { $0 }
    }

    public func registerSlotFiles(_ names: [String]) {
        self.prepareQueue.async { [weak self] in
            guard let self = self else {
                return
            }
            let added = Set(names).subtracting(self.slotFileNames)
            guard !added.isEmpty else {
                return
            }
            self.slotFileNames.formUnion(added)
            self.refreshSlotFiles()
        }
    }

    public func setSlot(_ index: Int, occupied: Bool) {
        let change: (Set<Int>) -> Set<Int> = { occupied ? $0.union([index]) : $0.subtracting([index]) }
        _ = self.occupiedSlotsValue.modify(change)
        if let accountManager = HiddenChatsStorage.accountManager {
            _ = HiddenChatsStorage.updateOccupiedSlots(accountManager: accountManager, change).start()
        }
        self.refreshSlotFiles()
    }

    public func refreshSlotFiles() {
        self.prepareQueue.async { [weak self] in
            guard let self = self, self.slotsReady, let store = self.store else {
                return
            }
            try? store.ensureSlotFiles(names: Array(self.slotFileNames).sorted())
            try? store.refreshSlotFiles()
        }
    }

    public var spaceStore: HiddenSpaceStore? {
        return self.store
    }

    public func evaluate(query: String, account: Account, origin: PlatformHost) {
        assert(Thread.isMainThread)
        guard self.gate != nil, let normalized = HiddenSpacePhrase.normalize(query) else {
            self.cancel()
            return
        }
        self.enterTarget = EnterTarget(query: normalized, account: account, origin: origin)
        self.submit(normalized)
    }

    public func cleared(for query: String) -> Signal<Void, NoError> {
        guard self.gate != nil, let normalized = HiddenSpacePhrase.normalize(query) else {
            return .single(Void())
        }
        return Signal { [weak self] subscriber in
            let isActive = Atomic<Bool>(value: true)
            Queue.mainQueue().async {
                if isActive.with({ $0 }) {
                    self?.submit(normalized)
                }
            }
            guard let self = self else {
                subscriber.putNext(Void())
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let disposable = (self.clearedQuery.get() |> filter { $0 == normalized } |> take(1)).start(next: { _ in
                subscriber.putNext(Void())
                subscriber.putCompletion()
            })
            return ActionDisposable {
                _ = isActive.swap(false)
                disposable.dispose()
            }
        }
    }

    public func cancel() {
        assert(Thread.isMainThread)
        self.enterTarget = nil
        self.submittedQuery = nil
        self.gate?.cancel()
    }

    private func submit(_ normalized: String) {
        guard let gate = self.gate, let store = self.store, self.submittedQuery != normalized else {
            return
        }
        if !FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("header").path) {
            self.clearedQuery.set(normalized)
            return
        }
        self.submittedQuery = normalized
        self.clearedQuery.set(nil)
        gate.evaluate(normalized) { [weak self] outcome in
            guard let self = self else {
                return
            }
            if self.submittedQuery == normalized {
                self.submittedQuery = nil
            }
            switch outcome {
            case let .matched(slot):
                if let target = self.enterTarget, target.query == normalized, let account = target.account, let origin = target.origin {
                    self.enterTarget = nil
                    self.enter?(account, slot, origin)
                }
            case .notMatched:
                self.clearedQuery.set(normalized)
            case .superseded:
                break
            }
        }
    }

    public func updatePhrase(account: Account, phrase: String, repeated: String, change: Bool?, reply: @escaping (String) -> Void) {
        guard let normalized = HiddenSpacePhrase.normalize(phrase) else { return reply("phrase") }
        guard HiddenSpacePhrase.normalize(repeated) == normalized else { return reply("repeat") }
        guard let store = self.store else { return reply("unavailable") }
        guard let change else { return reply("ok") }
        let hidden = HiddenChatsContext.context(for: account)
        DispatchQueue.global(qos: .userInitiated).async {
            let result: String
            do {
                if change {
                    try hidden.changePhrase(to: normalized, store: store)
                } else {
                    let creation = try store.create(phrase: normalized, avoiding: self.occupiedSlots)
                    self.setSlot(creation.slot.index, occupied: true)
                }
                result = "ok"
            } catch HiddenSpaceError.phraseInUse where change {
                result = "inUse"
            } catch {
                result = "failed"
            }
            DispatchQueue.main.async { reply(result) }
        }
    }
}
