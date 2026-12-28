import Foundation
import LoomCore
import LoomTelegram

enum RichEditorLoom {
    static func requiredDocument(_ name: String) -> Document {
        guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom"),
              let document = try? Document(data: Data(contentsOf: url), limits: .bundled) else {
            preconditionFailure("Invalid bundled \(name) document")
        }
        return document
    }

    static func evaluate<Output: LoomArgument>(_ name: String, _ handler: String, _ arguments: [any LoomValueConvertible], output: String) -> Output? {
        let storage = Thread.current.threadDictionary, key = "RichTextEditor.\(name)"
        let runtime = storage[key] as? LoomRule ?? LoomRule(document: requiredDocument(name), trust: .app)
        storage[key] = runtime
        return runtime.run(handler, arguments.map(\.loomValue), reading: output).flatMap(Output.init(loomArgument:))
    }
}
