public struct AIFloatingSlot<Assistant: AnyObject> {
    public var assistant: Assistant?
    private weak var context: AnyObject?

    public init() {}

    public mutating func follow(_ next: AnyObject) {
        guard context !== next else { return }
        context = next
        assistant = nil
    }
}
