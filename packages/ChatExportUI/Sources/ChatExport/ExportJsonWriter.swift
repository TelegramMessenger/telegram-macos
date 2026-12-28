import ExportArchive
import Foundation
import TelegramRust
#if canImport(CoreFoundation)
import CoreFoundation
#endif

package final class ExportJsonWriter {
    private let baseURL, url: URL
    var handle: FileHandle?
    private var session: UInt64 = 0
    package private(set) var writeError: Error?

    package init(baseURL: URL) {
        self.baseURL = baseURL
        self.url = baseURL.appendingPathComponent("result.json")
    }

    deinit { if session != 0 { _ = loom_bridge_free(session) } }

    package func begin(about: String) throws {
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true, attributes: nil)
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil)
        handle = try FileHandle.openForWriting(to: url)
        if session != 0 { _ = loom_bridge_free(session); session = 0 }
        let aboutBytes = Array(about.utf8)
        guard let opened = telegram_export_text_json_open(0, aboutBytes, aboutBytes.count).object else {
            throw CocoaError(.fileWriteUnknown)
        }
        session = opened
        step([0])
    }

    package func writeSection(_ key: String, object: Any) {
        guard canWrite else { return }
        var input: [UInt8] = [1]
        ExportWire.appendString(key, to: &input)
        appendNodes(object, to: &input)
        step(input)
    }

    package func beginChats(about: String) {
        guard canWrite else { return }
        var input: [UInt8] = [2]
        ExportWire.appendString(about, to: &input)
        step(input)
    }

    package func beginChat(name: String, type: String, id: Int64) {
        guard canWrite else { return }
        var input: [UInt8] = [3]
        ExportWire.appendString(name, to: &input)
        ExportWire.appendString(type, to: &input)
        ExportWire.appendI64(id, to: &input)
        step(input)
    }

    package func appendMessage(_ object: [String: Any]) {
        guard canWrite else { return }
        var input: [UInt8] = [4]
        appendNodes(object, to: &input)
        step(input)
    }

    package func endChat() {
        guard canWrite else { return }
        step([6])
    }

    package func endChats() {
        guard canWrite else { return }
        step([7])
    }

    @discardableResult
    package func finish() -> URL {
        if canWrite { step([8]) }
        handle?.closeFile()
        handle = nil
        if session != 0 { _ = loom_bridge_free(session); session = 0 }
        return url
    }

    private var canWrite: Bool { writeError == nil && handle != nil && session != 0 }

    private func step(_ input: [UInt8]) {
        guard writeError == nil, let handle, session != 0 else { return }
        guard let out = telegram_export_text_json_step(session, input, input.count).bytes else { return }
        guard !out.isEmpty else { return }
        do {
            try ExportFiles.writeBytes(out, to: handle)
        } catch {
            writeError = error
        }
    }

    private func appendNodes(_ root: Any, to out: inout [UInt8]) {
        let countOffset = out.count
        ExportWire.appendU32(0, to: &out)
        var count = 0
        func visit(_ value: Any) {
            count += 1
            if value is NSNull {
                out.append(0)
            } else if type(of: value) == Bool.self, let b = value as? Bool {
                out.append(b ? 2 : 1)
            } else if let s = value as? String {
                out.append(5); ExportWire.appendString(s, to: &out)
            } else if let i = value as? Int {
                out.append(3); ExportWire.appendI64(Int64(i), to: &out)
            } else if let i = value as? Int64 {
                out.append(3); ExportWire.appendI64(i, to: &out)
            } else if let i = value as? Int32 {
                out.append(3); ExportWire.appendI64(Int64(i), to: &out)
            } else if let i = value as? UInt32 {
                out.append(3); ExportWire.appendI64(Int64(i), to: &out)
            } else if let i = value as? Int16 {
                out.append(3); ExportWire.appendI64(Int64(i), to: &out)
            } else if let i = value as? Int8 {
                out.append(3); ExportWire.appendI64(Int64(i), to: &out)
            } else if let i = value as? UInt16 {
                out.append(3); ExportWire.appendI64(Int64(i), to: &out)
            } else if let i = value as? UInt8 {
                out.append(3); ExportWire.appendI64(Int64(i), to: &out)
            } else if let d = value as? Double {
                out.append(4); ExportWire.appendF64(d, to: &out)
            } else if let f = value as? Float {
                out.append(4); ExportWire.appendF64(Double(f), to: &out)
            } else if let list = value as? [Any] {
                out.append(6); ExportWire.appendU32(list.count, to: &out)
                for item in list { visit(item) }
            } else if let dict = value as? [String: Any] {
                out.append(7); ExportWire.appendU32(dict.count, to: &out)
                for (k, v) in dict {
                    count += 1; out.append(5); ExportWire.appendString(k, to: &out)
                    visit(v)
                }
            } else if let n = value as? NSNumber {
                #if canImport(CoreFoundation)
                if CFGetTypeID(n) == CFBooleanGetTypeID() {
                    out.append(n.boolValue ? 2 : 1)
                    return
                }
                #endif
                out.append(4); ExportWire.appendF64(n.doubleValue, to: &out)
            } else {
                out.append(4); ExportWire.appendF64(.nan, to: &out)
            }
        }
        visit(root)
        var v = UInt32(count).littleEndian
        out[countOffset] = UInt8(truncatingIfNeeded: v); v >>= 8
        out[countOffset + 1] = UInt8(truncatingIfNeeded: v); v >>= 8
        out[countOffset + 2] = UInt8(truncatingIfNeeded: v); v >>= 8
        out[countOffset + 3] = UInt8(truncatingIfNeeded: v)
    }
}

extension FileHandle {
    static func openForWriting(to url: URL) throws -> FileHandle {
        try ExportFiles.openForWriting(to: url)
    }

    func writeUTF8(_ string: String) throws {
        try ExportFiles.writeUTF8(string, to: self)
    }
}
