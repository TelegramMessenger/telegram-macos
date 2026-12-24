import Foundation

public protocol StudioMetadata {
    func object(_ bytes: Data) throws -> [String: Any]
    func decode<T: Decodable>(_ type: T.Type, from bytes: Data) throws -> T
    func pendingInputs(_ error: Error) -> [Data]?
    func prepare(_ inputs: [Data], completion: @escaping (Error?) -> Void)
}
