import Foundation
import LoomPlugins

struct StudioPluginMetadata: StudioMetadata {
    func object(_ bytes: Data) throws -> [String: Any] { try LoomPluginMetadata.developerObject(bytes) }
    func decode<T: Decodable>(_ type: T.Type, from bytes: Data) throws -> T { try LoomPluginMetadata.decode(type, from: bytes) }
    func pendingInputs(_ error: Error) -> [Data]? { (error as? LoomPluginMetadataPending)?.inputs }
    func prepare(_ inputs: [Data], completion: @escaping (Error?) -> Void) { LoomPluginMetadata.prepare(inputs, completion: completion) }
}
