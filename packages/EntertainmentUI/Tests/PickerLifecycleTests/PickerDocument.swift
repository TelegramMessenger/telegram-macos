import Foundation
import LoomCompiler
import LoomCore

enum PickerDocument {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/EntertainmentUI/Loom").standardizedFileURL

    static func compiled(_ name: String, adding check: String = "") throws -> Document {
        let source = try String(contentsOf: folder.appendingPathComponent("entertainment.\(name).loom"), encoding: .utf8)
        return try LoomCompiler.compile(source.replacingOccurrences(of: "\r\n", with: "\n") + check)
    }

    static func runner(_ name: String) throws -> (String, Value...) -> LoomRecord {
        let runtime = LoomRule(document: try compiled(name), trust: .app)
        return { (event: String, arguments: Value...) -> LoomRecord in
            guard case let .record(result)? = runtime.run(event, arguments, reading: "result") else { return LoomRecord() }
            return result
        }
    }
}
