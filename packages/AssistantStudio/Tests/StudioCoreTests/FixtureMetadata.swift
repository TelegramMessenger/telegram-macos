import Foundation
@testable import StudioCore

final class FixtureMetadata: StudioMetadata {
    struct Pending: Error { let inputs: [Data] }

    var isPending = false
    private(set) var prepared: [[Data]] = []
    private(set) var decoded = 0
    private var completions: [(Error?) -> Void] = []

    func object(_ bytes: Data) throws -> [String: Any] {
        if isPending { throw Pending(inputs: [bytes]) }
        decoded += 1
        guard let object = StudioJSON.object(bytes) else { throw StudioError("Expected a JSON object") }
        return object
    }

    func decode<T: Decodable>(_ type: T.Type, from bytes: Data) throws -> T {
        if isPending { throw Pending(inputs: [bytes]) }
        return try JSONDecoder().decode(type, from: bytes)
    }

    func pendingInputs(_ error: Error) -> [Data]? { (error as? Pending)?.inputs }

    func prepare(_ inputs: [Data], completion: @escaping (Error?) -> Void) {
        prepared.append(inputs)
        completions.append(completion)
    }

    func finish(_ error: Error? = nil) {
        isPending = false
        let waiting = completions
        completions = []
        for completion in waiting { completion(error) }
    }
}
