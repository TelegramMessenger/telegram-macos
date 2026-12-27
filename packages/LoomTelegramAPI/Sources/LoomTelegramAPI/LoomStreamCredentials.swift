import Foundation
import LoomCore

final class LoomStreamCredentials {
    private let lock = NSLock()
    private var entries: [String: (url: String, key: String)] = [:]

    func value(_ args: [Value]) -> Value {
        guard args.count == 2, let reference = args.first?.asString else { return .string("") }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[reference] else { return .string("") }
        switch args.last?.asString {
        case "server-url": return .string(entry.url)
        case "stream-key": return .string(entry.key)
        default: return .string("")
        }
    }

    func subscribe(_ backend: any LoomAppDataBackend, request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        var current: String? = ""
        update(.null)
        let deliver: (LoomAppDataUpdate) -> Void = { payload in
            let credentials: (String, String)?
            if case let .record(fields) = payload.value, let url = fields["url"]?.asString, let key = fields["key"]?.asString {
                credentials = (url, key)
            } else {
                credentials = nil
            }
            self.lock.lock()
            guard let previous = current else { self.lock.unlock(); return }
            self.entries[previous] = nil
            let reference = UUID().uuidString
            current = reference
            self.entries[reference] = credentials
            self.lock.unlock()
            if let (_, key) = credentials {
                update(["reference": .string(reference), "keyLength": .int(key.count)])
            } else {
                update(payload.value == .null ? .null : ["failed": true])
            }
        }
        let cancel = request.values.isEmpty ? backend.startScoped(request, for: call, deliver)
            : backend.hub.subscribe([.string(request.operation.rawValue)] + request.values, start: { backend.start(request, $0) }, deliver)
        return {
            cancel()
            self.lock.lock()
            if let current { self.entries[current] = nil }
            current = nil
            self.lock.unlock()
        }
    }
}
