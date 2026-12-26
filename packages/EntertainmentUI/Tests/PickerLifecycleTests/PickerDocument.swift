import Foundation
import LoomCompiler
import LoomCore

enum PickerDocument {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/EntertainmentUI/Loom").standardizedFileURL

    static func compiled(_ name: String, adding check: String = "") throws -> Document {
        let source = try String(contentsOf: folder.appendingPathComponent("entertainment.\(name).loom"), encoding: .utf8)
        return try LoomCompiler.compile(source.replacingOccurrences(of: "\r\n", with: "\n") + check)
    }
}
