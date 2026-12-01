import Foundation

struct RemoteAnimationsMemory {
    let byteLimit: Int
    private var entries: [String: Data] = [:]
    private var order: [String] = []
    private(set) var byteCount = 0

    init(byteLimit: Int) {
        self.byteLimit = byteLimit
    }

    var count: Int {
        return self.entries.count
    }

    func contains(_ name: String) -> Bool {
        return self.entries[name] != nil
    }

    mutating func take(_ name: String) -> Data? {
        guard let data = self.entries[name] else {
            return nil
        }
        if let index = self.order.firstIndex(of: name) {
            self.order.remove(at: index)
        }
        self.order.append(name)
        return data
    }

    mutating func insert(_ data: Data, for name: String) {
        if let previous = self.entries.updateValue(data, forKey: name) {
            self.byteCount -= previous.count
            if let index = self.order.firstIndex(of: name) {
                self.order.remove(at: index)
            }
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
