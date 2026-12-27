import ExportArchive
import Foundation
import TelegramRust

package final class ExportJsonWriter {
    private let baseURL: URL
    private let url: URL
    var handle: FileHandle?
    package private(set) var writeError: Error?

    private var text: ExportTextObject?
    private var pending = ExportText()

    package init(baseURL: URL) {
        self.baseURL = baseURL
        self.url = baseURL.appendingPathComponent("result.json")
    }

    package func begin(about: String) throws {
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true, attributes: nil)
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil)
        handle = try FileHandle.openForWriting(to: url)
        text = try ExportText { $0.bytes = Array(about.utf8) }.object(telegram_export_json_open)
        flush()
    }

    package func writeSection(_ key: String, object: Any) {
        append {
            $0.put(tag: 0)
            $0.put(key)
            $0.put(json: object)
        }
        flush()
    }

    package func beginChats(about: String) {
        append {
            $0.put(tag: 1)
            $0.put(about)
        }
    }

    package func beginChat(name: String, type: String, id: Int64) {
        append {
            $0.put(tag: 2)
            $0.put(name)
            $0.put(type)
            $0.put(id)
        }
    }

    package func appendMessage(_ object: [String: Any]) {
        append {
            $0.put(tag: 3)
            $0.put(json: object)
        }
    }

    package func endChat() {
        append { $0.put(tag: 4) }
        flush()
    }

    package func endChats() {
        append { $0.put(tag: 5) }
    }

    @discardableResult
    package func finish() -> URL {
        append { $0.put(tag: 6) }
        flush()
        handle?.closeFile()
        handle = nil
        return url
    }

    private func append(_ write: (inout ExportText) -> Void) {
        guard writeError == nil, handle != nil else { return }
        write(&pending)
        if pending.bytes.count >= ExportText.batch { flush() }
    }

    private func flush() {
        guard writeError == nil, let handle, let text else { return }
        do {
            try ExportFiles.writeAll(pending.answer(telegram_export_json_write, text.id), to: handle)
        } catch {
            writeError = error
        }
        pending.bytes.removeAll(keepingCapacity: true)
    }
}

private extension ExportText {
    mutating func put(json value: Any) {
        switch value {
        case let value as String:
            put(tag: 5)
            put(value)
        case let value as Int:
            put(tag: 3)
            put(value)
        case let value as Bool:
            put(tag: value ? 2 : 1)
        case let value as [String: Any]:
            put(tag: 7)
            put(Int32(value.count))
            for (key, value) in value {
                put(tag: 5)
                put(key)
                put(json: value)
            }
        case let value as [Any]:
            put(tag: 6)
            put(value) { $0.put(json: $1) }
        case let value as Int64:
            put(tag: 3)
            put(value)
        default:
            put(tag: 4)
            put(Int64(bitPattern: (value as? Double ?? .nan).bitPattern))
        }
    }
}

extension FileHandle {
    static func openForWriting(to url: URL) throws -> FileHandle {
        try ExportFiles.openForWriting(to: url)
    }

    func writeUTF8(_ string: String) throws {
        try ExportFiles.writeAll(Array(string.utf8), to: self)
    }
}
