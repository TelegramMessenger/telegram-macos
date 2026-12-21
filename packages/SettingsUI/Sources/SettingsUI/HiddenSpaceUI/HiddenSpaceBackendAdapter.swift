import Foundation
import HiddenChats
import HiddenSpace
import TelegramCore

extension HiddenSpaceSlot: @retroactive HiddenChatsSpaceSlot {
}

extension HiddenSpaceStore: @retroactive HiddenChatsSpaceStore {
    public func changePhrase(of slot: any HiddenChatsSpaceSlot, to phrase: String) throws -> any HiddenChatsSpaceSlot {
        guard let concrete = slot as? HiddenSpaceSlot else {
            throw HiddenSpaceError.slotChanged
        }
        return try self.changePhrase(of: concrete, to: phrase)
    }

    public func remove(_ slot: any HiddenChatsSpaceSlot) throws {
        guard let concrete = slot as? HiddenSpaceSlot else {
            throw HiddenSpaceError.slotChanged
        }
        try self.remove(concrete)
    }
}

private final class HiddenSpaceGateAdapter: HiddenChatsSpaceGate {
    private let gate: HiddenSpaceGate

    init(store: HiddenSpaceStore) {
        self.gate = HiddenSpaceGate(store: store)
    }

    func evaluate(_ query: String, completion: @escaping (HiddenChatsSpaceGateOutcome) -> Void) {
        self.gate.evaluate(query) { outcome in
            switch outcome {
            case .notMatched:
                completion(.notMatched)
            case let .matched(slot):
                completion(.matched(slot))
            case .superseded:
                completion(.superseded)
            }
        }
    }

    func cancel() {
        self.gate.cancel()
    }
}

public func installHiddenSpaceBackend() {
    HiddenChatsEntry.shared.backend = HiddenChatsSpaceBackend(
        makeStore: { directory in
            return HiddenSpaceStore(directory: directory)
        },
        makeGate: { store in
            guard let concrete = store as? HiddenSpaceStore else {
                preconditionFailure("HiddenSpaceStore expected")
            }
            return HiddenSpaceGateAdapter(store: concrete)
        },
        normalizePhrase: { query in
            return HiddenSpacePhrase.normalize(query)
        },
        slotChangedError: {
            return HiddenSpaceError.slotChanged
        }
    )
}

public func updateHiddenSpacePhrase(account: Account, phrase: String, repeated: String, change: Bool?, reply: @escaping (String) -> Void) {
    guard let normalized = HiddenSpacePhrase.normalize(phrase) else { return reply("phrase") }
    guard HiddenSpacePhrase.normalize(repeated) == normalized else { return reply("repeat") }
    let entry = HiddenChatsEntry.shared
    guard let store = entry.spaceStore as? HiddenSpaceStore else { return reply("unavailable") }
    guard let change else { return reply("ok") }
    let hidden = HiddenChatsContext.context(for: account)
    DispatchQueue.global(qos: .userInitiated).async {
        let result: String
        do {
            if change {
                try hidden.changePhrase(to: normalized, store: store)
            } else {
                let creation = try store.create(phrase: normalized, avoiding: entry.occupiedSlots)
                entry.setSlot(creation.slot.index, occupied: true)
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
