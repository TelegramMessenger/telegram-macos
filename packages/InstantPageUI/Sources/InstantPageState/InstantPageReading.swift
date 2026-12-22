public struct InstantPageReading {
    public private(set) var details: [Int: Bool] = [:]
    public private(set) var position: (block: Int, offset: Double)?
    private var opened = false

    public init() {}

    public mutating func open(at saved: (block: Int, offset: Double)?) {
        if !opened { position = saved }
        opened = true
    }

    public mutating func restore(_ saved: [(index: Int, expanded: Bool)]) {
        for detail in saved { details[detail.index] = detail.expanded }
    }
}
