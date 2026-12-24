import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Glibc)
import Glibc
private let writeBytes = Glibc.write
#elseif canImport(Musl)
import Musl
private let writeBytes = Musl.write
#else
private let writeBytes = Darwin.write
#endif

package final class ExportJsonWriter {
    private let baseURL: URL
    private let url: URL
    var handle: FileHandle?
    package private(set) var writeError: Error?

    private var chatsOpen = false
    private var chatsListNeedsComma = false
    private var messagesNeedComma = false

    package init(baseURL: URL) {
        self.baseURL = baseURL
        self.url = baseURL.appendingPathComponent("result.json")
    }

    package func begin(about: String) throws {
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true, attributes: nil)
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil)
        handle = try FileHandle.openForWriting(to: url)
        write("{\n")
        write("\"about\": \(jsonScalar(about))")
    }

    package func writeSection(_ key: String, object: Any) {
        write(",\n\(jsonScalar(key)): \(serialize(object))")
    }

    package func beginChats(about: String) {
        write(",\n\"chats\": {\n\"about\": \(jsonScalar(about)),\n\"list\": [")
        chatsOpen = true
        chatsListNeedsComma = false
    }

    package func beginChat(name: String, type: String, id: Int64) {
        write(chatsListNeedsComma ? ",\n" : "\n")
        chatsListNeedsComma = true
        write("{\n\"name\": \(jsonScalar(name)),\n\"type\": \(jsonScalar(type)),\n\"id\": \(id),\n\"messages\": [")
        messagesNeedComma = false
    }

    package func appendMessage(_ object: [String: Any]) {
        write(messagesNeedComma ? ",\n" : "\n")
        messagesNeedComma = true
        write(serialize(object))
    }

    package func endChat() {
        write("]\n}")
    }

    package func endChats() {
        if chatsOpen {
            write("\n]\n}")
            chatsOpen = false
        }
    }

    @discardableResult
    package func finish() -> URL {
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
            try handle.writeUTF8(string)
        } catch {
            writeError = error
        }
    }
}

extension FileHandle {
    static func openForWriting(to url: URL) throws -> FileHandle {
        #if os(Windows)
        var buffer = [UInt16](repeating: 0, count: 1 << 15)
        let length = Int(GetFullPathNameW(Array(url.path.utf16) + [0], DWORD(buffer.count), &buffer, nil))
        let full = length > 0 && length < buffer.count ? String(decoding: buffer[..<length], as: UTF16.self) : url.path
        let extended: String
        if full.hasPrefix("\\\\?\\") || full.hasPrefix("\\\\.\\") {
            extended = full
        } else if full.hasPrefix("\\\\") {
            extended = "\\\\?\\UNC\\" + full.dropFirst(2)
        } else {
            extended = "\\\\?\\" + full
        }
        return try FileHandle(forWritingTo: URL(fileURLWithPath: extended))
        #else
        return try FileHandle(forWritingTo: url)
        #endif
    }

    func writeUTF8(_ string: String) throws {
        #if os(Windows)
        try write(contentsOf: Data(string.utf8))
        #else
        var pending = Array(string.utf8)
        while !pending.isEmpty {
            let written = writeBytes(fileDescriptor, pending, pending.count)
            if written > 0 {
                pending.removeFirst(written)
            } else if written == 0 || errno != EINTR {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(written < 0 ? errno : EIO))
            }
        }
        #endif
    }
}
