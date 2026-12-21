import InputDataUI
import LoomCore

enum PeerInfoStructure {
    static func makeRuntime(document: String = "peer.info.structure", environment: LoomEnvironment? = nil, libraries: LoomLibraries = .standard) throws -> LoomRuntime {
        let source = LoomScreenSource.bundled(id: document, bundle: .module)
        return LoomRuntime(document: try source.bundledDocument(), environment: environment, libraries: libraries, trust: .app)
    }

    static func resolve(_ handler: String, _ input: Value, document: String = "peer.info.structure", environment: LoomEnvironment? = nil, libraries: LoomLibraries = .standard) -> Value {
        do {
            let runtime = try makeRuntime(document: document, environment: environment, libraries: libraries)
            guard runtime.handle(handler, [input]), let result = runtime.value(of: "result") else {
                assertionFailure("Missing profile handler \(handler)")
                return .null
            }
            return result
        } catch {
            assertionFailure("Cannot load profile structure: \(error)")
            return .null
        }
    }

    static func record(_ handler: String, _ input: LoomRecord, document: String = "peer.info.structure", environment: LoomEnvironment? = nil, libraries: LoomLibraries = .standard) -> LoomRecord {
        guard case let .record(fields) = resolve(handler, .record(input), document: document, environment: environment, libraries: libraries) else { return [:] }
        return fields
    }
}
