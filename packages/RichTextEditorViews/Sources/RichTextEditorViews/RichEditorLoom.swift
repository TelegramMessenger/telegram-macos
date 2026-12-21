import Foundation
import LoomCore

enum RichEditorLoom {
    static func document(_ name: String) -> Document? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom") else { return nil }
        return try? Document(data: Data(contentsOf: url), limits: .bundled)
    }

    static func requiredDocument(_ name: String) -> Document {
        guard let document = document(name) else { preconditionFailure("Invalid bundled \(name) document") }
        return document
    }
}
