import LoomCore

struct InstantPageStoredState: Codable {
    struct Details: Codable {
        let index: Int32
        let expanded: Bool
        let details: [Details]
    }

    let block: Int32?
    let offset: Double
    let details: [Details]

    var position: Value? { block.map { .record(["block": .int(Int($0)), "offset": .double(offset)]) } }
}
