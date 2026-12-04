import Foundation

public enum HiddenChatsSpaceError: Error, Equatable {
    case slotChanged
}

public protocol HiddenChatsSpaceSlot: AnyObject {
    var index: Int { get }
    var directory: URL { get }
    func readPaddedSealedFile(name: String, label: String) -> Data?
    func writePaddedSealedFile(_ data: Data, name: String, label: String) throws
    func scrubFile(name: String) throws
}

public protocol HiddenChatsSpaceStore: AnyObject {
    var directory: URL { get }
    var usesUniformSlots: Bool { get }
    func prepare() throws
    func legacyOccupiedSlots() throws -> Set<Int>
    func adoptUniformSlots() throws
    func ensureSlotFiles(names: [String]) throws
    func refreshSlotFiles() throws
    func changePhrase(of slot: any HiddenChatsSpaceSlot, to phrase: String) throws -> any HiddenChatsSpaceSlot
    func remove(_ slot: any HiddenChatsSpaceSlot) throws
}

public enum HiddenChatsSpaceGateOutcome {
    case notMatched
    case matched(any HiddenChatsSpaceSlot)
    case superseded
}

public protocol HiddenChatsSpaceGate: AnyObject {
    func evaluate(_ query: String, completion: @escaping (HiddenChatsSpaceGateOutcome) -> Void)
    func cancel()
}

public struct HiddenChatsSpaceBackend {
    public let makeStore: (URL) -> any HiddenChatsSpaceStore
    public let makeGate: (any HiddenChatsSpaceStore) -> any HiddenChatsSpaceGate
    public let normalizePhrase: (String) -> String?
    public let slotChangedError: () -> Error

    public init(
        makeStore: @escaping (URL) -> any HiddenChatsSpaceStore,
        makeGate: @escaping (any HiddenChatsSpaceStore) -> any HiddenChatsSpaceGate,
        normalizePhrase: @escaping (String) -> String?,
        slotChangedError: @escaping () -> Error
    ) {
        self.makeStore = makeStore
        self.makeGate = makeGate
        self.normalizePhrase = normalizePhrase
        self.slotChangedError = slotChangedError
    }
}
