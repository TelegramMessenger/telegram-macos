import Foundation
import LoomCore

enum EditableLoom {
    static func document(_ name: String) -> Document? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom") else { return nil }
        return try? Document(data: Data(contentsOf: url), limits: .bundled)
    }

    static func runtime(_ name: String) -> LoomRule? {
        document(name).map { LoomRule(document: $0, trust: .app) }
    }
}
