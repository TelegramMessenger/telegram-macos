import Foundation
import LoomCore

enum EditableLoom {
    static let token = document("input.editable.token")

    static func document(_ name: String) -> Document? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom") else { return nil }
        return try? Document(data: Data(contentsOf: url), limits: .bundled)
    }

    static func runtime(_ name: String) -> LoomRuntime? {
        document(name).map { LoomRuntime(document: $0, lazy: true, trust: .app) }
    }
}
