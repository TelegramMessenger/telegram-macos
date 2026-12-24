import Foundation

public struct RemoteAnimationsMemory {
    let byteLimit: Int
    private var entries: [String: Data] = [:]
    private var order: [String] = []
    private(set) var byteCount = 0

    public init(byteLimit: Int) {
        self.byteLimit = byteLimit
    }

    public func contains(_ name: String) -> Bool {
        return self.entries[name] != nil
    }

    public mutating func take(_ name: String) -> Data? {
        guard let data = self.entries[name] else { return nil }
        self.order.removeAll { $0 == name }
        self.order.append(name)
        return data
    }

    public mutating func insert(_ data: Data, for name: String) {
        if let previous = self.entries.updateValue(data, forKey: name) {
            self.byteCount -= previous.count
            self.order.removeAll { $0 == name }
        }
        self.byteCount += data.count
        self.order.append(name)
        while self.byteCount > self.byteLimit, self.order.count > 1, let oldest = self.order.first {
            self.order.removeFirst()
            if let removed = self.entries.removeValue(forKey: oldest) {
                self.byteCount -= removed.count
            }
        }
    }
}
