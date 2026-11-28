public struct DesktopPointerGate: Equatable, Sendable {
    public enum Forward: Equatable, Sendable {
        case enter
        case exit
    }

    public private(set) var inside = false
    public private(set) var controlling = false
    public private(set) var forwarded = false

    public init() {}

    public var passesEvents: Bool {
        controlling
    }

    public mutating func mouseEntered() -> Forward? {
        inside = true
        return sync()
    }

    public mutating func mouseExited() -> Forward? {
        inside = false
        return sync()
    }

    public mutating func setControlling(_ value: Bool) -> Forward? {
        controlling = value
        return sync()
    }

    public mutating func detach() -> Forward? {
        inside = false
        controlling = false
        return sync()
    }

    private mutating func sync() -> Forward? {
        let wanted = inside && controlling
        guard wanted != forwarded else {
            return nil
        }
        forwarded = wanted
        return wanted ? .enter : .exit
    }
}

public enum DesktopReleaseKeys {
    public static let control: UInt = 1 << 18
    public static let option: UInt = 1 << 19
    public static let shift: UInt = 1 << 17
    public static let command: UInt = 1 << 20

    public static func releases(_ flags: UInt) -> Bool {
        flags & (control | option | shift | command) == control | option
    }
}
