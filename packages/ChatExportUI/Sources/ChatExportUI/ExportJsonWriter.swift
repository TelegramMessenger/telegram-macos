import Foundation

final class ExportJsonWriter {
    private let baseURL: URL
    private let url: URL
    private var handle: FileHandle?
    private(set) var writeError: Error?

    private var chatsOpen = false
    private var chatsListNeedsComma = false
    private var messagesNeedComma = false

    init(baseURL: URL) {
        self.baseURL = baseURL
        self.url = baseURL.appendingPathComponent("result.json")
    }

    func begin(about: String) throws {
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true, attributes: nil)
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil)
        handle = try FileHandle(forWritingTo: url)
        write("{\n")
        write("\"about\": \(jsonScalar(about))")
    }

    func writeSection(_ key: String, object: Any) {
        write(",\n\(jsonScalar(key)): \(serialize(object))")
    }

    func beginChats(about: String) {
        write(",\n\"chats\": {\n\"about\": \(jsonScalar(about)),\n\"list\": [")
        chatsOpen = true
        chatsListNeedsComma = false
    }

    func beginChat(name: String, type: String, id: Int64) {
        write(chatsListNeedsComma ? ",\n" : "\n")
        chatsListNeedsComma = true
        write("{\n\"name\": \(jsonScalar(name)),\n\"type\": \(jsonScalar(type)),\n\"id\": \(id),\n\"messages\": [")
        messagesNeedComma = false
    }

    func appendMessage(_ object: [String: Any]) {
        write(messagesNeedComma ? ",\n" : "\n")
        messagesNeedComma = true
        write(serialize(object))
    }

    func endChat() {
        write("]\n}")
    }

    func endChats() {
        if chatsOpen {
            write("\n]\n}")
            chatsOpen = false
        }
    }

    @discardableResult
    func finish() -> URL {
        endChats()
        write("\n}\n")
        handle?.closeFile()
        handle = nil
        return url
    }

    // MARK: - Serialization

    private func serialize(_ object: Any) -> String {
        if JSONSerialization.isValidJSONObject(object),
           let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        if object is [Any] {
            return "[]"
        }
        if object is [AnyHashable: Any] {
            return "{}"
        }
        return jsonScalar("\(object)")
    }

    private func jsonScalar(_ value: Any) -> String {
        if let string = value as? String {
            if let data = try? JSONSerialization.data(withJSONObject: [string], options: []),
               var string = String(data: data, encoding: .utf8) {
                string.removeFirst()
                string.removeLast()
                return string
            }
            return "\"\""
        }
        if let bool = value as? Bool {
            return bool ? "true" : "false"
        }
        return "\(value)"
    }

    private func write(_ string: String) {
        guard writeError == nil, let handle else {
            return
        }
        do {
            var pending = Array(string.utf8)
            while !pending.isEmpty {
                let written = Darwin.write(handle.fileDescriptor, pending, pending.count)
                if written > 0 {
                    pending = written == pending.count ? [] : Array(pending[written...])
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(written < 0 ? errno : EIO))
                }
            }
        } catch {
            writeError = error
        }
    }
}
