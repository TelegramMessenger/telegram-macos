import LoomCore

protocol LoomEncodableRecord: Encodable {}

extension LoomEncodableRecord {
    var loomValue: Value { (try? LoomValueEncoder.encode(self)) ?? .null }
}
