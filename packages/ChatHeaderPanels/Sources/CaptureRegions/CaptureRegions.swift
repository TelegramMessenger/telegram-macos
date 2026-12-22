public struct CaptureRect: Equatable, Sendable {
    public let x: Double, y: Double, width: Double, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var isEmpty: Bool { width == 0 || height == 0 }

    func union(_ other: CaptureRect) -> CaptureRect {
        let left = min(x, other.x), top = min(y, other.y)
        return CaptureRect(x: left, y: top, width: max(x + width, other.x + other.width) - left, height: max(y + height, other.y + other.height) - top)
    }
}

public enum CaptureRegionUpdate: Equatable, Sendable {
    case unchanged, apply(CaptureRect), clear
}

public struct CaptureRegions<Window: Hashable, Registration: Hashable> {
    private var registrations: [Window: Set<Registration>] = [:]

    public init() {}

    public mutating func add(_ registration: Registration, to window: Window) {
        registrations[window, default: []].insert(registration)
    }

    public mutating func remove(_ registration: Registration, from window: Window, bounds: [Registration: CaptureRect]) -> CaptureRegionUpdate? {
        guard registrations[window]?.remove(registration) != nil else { return nil }
        guard registrations[window]?.isEmpty == true else { return update(for: window, bounds: bounds) }
        registrations[window] = nil
        return .clear
    }

    public mutating func removeAll() -> [Window] {
        defer { registrations.removeAll() }
        return Array(registrations.keys)
    }

    public func update(for window: Window, bounds: [Registration: CaptureRect]) -> CaptureRegionUpdate {
        let combined = (registrations[window] ?? []).compactMap { bounds[$0] }.filter { !$0.isEmpty }.reduce(nil as CaptureRect?) { combined, rect in
            combined?.union(rect) ?? rect
        }
        return combined.map(CaptureRegionUpdate.apply) ?? .unchanged
    }
}
