public protocol AssistantQueueChange {
    var revision: String { get }
    var text: String? { get }
    init(text: String?)
}

public protocol AssistantQueueOffer {
    associatedtype Change: AssistantQueueChange
    var after: String { get }
    var turn: String? { get set }
    var change: Change? { get set }
    init(after: String)
}

public protocol AssistantQueueDelivery {
    associatedtype File
    associatedtype Native: AssistantQueueOffer
    var token: String { get }
    var order: Int32 { get }
    var typed: String? { get set }
    var plan: Bool { get }
    var file: File? { get }
    var native: Native? { get set }
    var attempted: Bool { get set }
    init(token: String, order: Int32, typed: String?, plan: Bool, file: File?)
}

public protocol AssistantQueueRecord {
    associatedtype Delivery: AssistantQueueDelivery
    var id: Int32 { get }
    var text: String { get set }
    var delivery: Delivery? { get set }
}

public protocol AssistantQueueStore: AnyObject {
    associatedtype Record: AssistantQueueRecord
    var records: [Record] { get }
    var persistent: Bool { get }
    var hasUnsavedRecords: Bool { get }
    var isStorageAvailable: Bool { get }
    func update(id: Int32, _ change: (inout Record) -> Void)
    func remove(ids: Set<Int32>)
    func flush()
    func beginDelivery(_ token: String) -> [Record]
}

public protocol AssistantQueueTurn {
    var id: String { get }
    var clientTurn: String? { get }
    var state: String { get }
    var delivered: String? { get }
}
