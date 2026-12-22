import Foundation
import MTProtoRustEngineMapping
import NetworkPrimitives

enum RustNetworkIdentity {
    private static let saltKey = "mtproto.routeMemory.salt.v1"
    static let memoryKey = "mtproto.routeMemory.v1"

    static func currentKey(gateways: [RustEngineNetworkRouter] = []) -> Data {
        return MTSha256(RustNetworkIdentity.salt() + Data("network".utf8)).prefix(16)
    }

    static func storedMemory() -> Data? {
        return UserDefaults.standard.data(forKey: RustNetworkIdentity.memoryKey)
    }

    static func storeMemory(_ memory: Data) {
        UserDefaults.standard.set(memory, forKey: RustNetworkIdentity.memoryKey)
    }

    private static func salt() -> Data {
        if let salt = UserDefaults.standard.data(forKey: RustNetworkIdentity.saltKey), salt.count == 16 {
            return salt
        }
        let salt = Data((0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) })
        UserDefaults.standard.set(salt, forKey: RustNetworkIdentity.saltKey)
        return salt
    }
}

final class RustNetworkWatcher {
    private let queue: DispatchQueue
    private let changed: () -> Void
    private(set) var gateways: [RustEngineNetworkRouter] = []
    private(set) var hasPath = false

    init(queue: DispatchQueue, changed: @escaping () -> Void) {
        self.queue = queue
        self.changed = changed
    }

    func start() {
        self.queue.async {
            self.hasPath = true
            self.changed()
        }
    }
}
