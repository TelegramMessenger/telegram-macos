import Foundation
import HiddenChats
import HiddenSpace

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
