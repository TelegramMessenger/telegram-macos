package protocol AssistantHistoryRecord {
    associatedtype Widget
    var id: Int32 { get }
    var outgoing: Bool { get }
    var widget: Widget? { get }
    var agent: Int? { get }
}

package protocol AssistantHistoryRecords {
    associatedtype Record: AssistantHistoryRecord
    var records: [Record] { get }
    var nextId: Int32 { get }
}
