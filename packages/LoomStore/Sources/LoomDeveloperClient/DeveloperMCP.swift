import Foundation
import LoomDeveloperBridge

public final class DeveloperMCP {
    private let client: DeveloperClient
    private var initialized = false
    private let configuredName: String?

    public init(client: DeveloperClient = DeveloperClient()) {
        self.client = client
        configuredName = client.name
    }

    public func respond(_ data: Data) -> [String: Any]? {
        let request = data.count <= DeveloperWire.frameLimit ? try? JSONSerialization.jsonObject(with: data) : nil
        let body = request.flatMap { JSONSerialization.isValidJSONObject($0) ? try? JSONSerialization.data(withJSONObject: $0) : nil } ?? Data()
        guard var reply = DeveloperWire.rules(4, [], [initialized ? 1 : 0] + body) as? [String: Any] else { return nil }
        let values = request as? [String: Any]
        if !(reply["id"] is NSNull) { reply["id"] = values?["id"] }
        if let name = reply.removeValue(forKey: "client") as? String {
            client.name = configuredName ?? (DeveloperMethod.validName(name) ? name : "MCP client")
            initialized = true
        }
        if let op = (reply.removeValue(forKey: "tool") as? String).flatMap(DeveloperMethod.init(rawValue:)) {
            var fields: [String: String] = [:]
            for (key, value) in (values?["params"] as? [String: Any])?["arguments"] as? [String: Any] ?? [:] {
                guard let field = Self.wireValue(key, value) else {
                    reply["error"] = ["code": -32602, "message": "Invalid argument type for \(key)."] as [String: Any]
                    return reply
                }
                fields[key] = field
            }
            do {
                var value = try client.call(op, params: fields, autoPair: true), images: [[String: Any]] = []
                if op == .previews || op == .design_review || op == .skin_screenshot, var review = value as? [String: Any] {
                    images = review.removeValue(forKey: "images") as? [[String: Any]] ?? []
                    value = review
                }
                let shot = op == .screenshot ? value as? [String: String] : nil
                let text = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])
                reply["result"] = ["content": (shot?["base64"] == nil ? [["type": "text", "text": String(decoding: text, as: UTF8.self)]] : [])
                    + (shot.map { [$0] } ?? images).compactMap { $0["base64"] as? String }.map { ["type": "image", "data": $0, "mimeType": "image/png"] }]
            } catch {
                reply["result"] = ["isError": true, "content": [["type": "text", "text": error.localizedDescription]]]
            }
        }
        return reply
    }

    private static func isJSONBool(_ value: Any) -> Bool {
        #if canImport(Darwin)
        if let number = value as? NSNumber { return CFGetTypeID(number) == CFBooleanGetTypeID() }
        #endif
        return type(of: value) == Bool.self || (value as? NSNumber).map { ["B", "c"].contains(String(cString: $0.objCType)) } ?? false
    }

    private static func jsonNumber(_ value: Any) -> NSNumber? {
        guard !isJSONBool(value) else { return nil }
        return value as? NSNumber ?? (value as? Int).map { NSNumber(value: $0) } ?? (value as? Double).map { NSNumber(value: $0) }
    }

    private static func jsonBool(_ value: Any) -> Bool? {
        isJSONBool(value) ? value as? Bool ?? (value as? NSNumber)?.boolValue : nil
    }

    static func wireValue(_ key: String, _ value: Any) -> String? {
        switch key {
        case "style", "theme": guard value is [String: Any] else { return nil }
        case "files": guard value is [String: String] else { return nil }
        case "screens":
            guard let ids = value as? [String], ids.allSatisfy(DeveloperMethod.validScreenID) else { return nil }
            return ids.joined(separator: ",")
        case "since":
            guard let number = jsonNumber(value) else { return nil }
            return number.stringValue
        case "budget", "seconds", "step", "offset", "to", "points", "color", "steps", "version", "limit", "tokens", "width":
            guard let number = jsonNumber(value), number.doubleValue == number.doubleValue.rounded(), number.doubleValue >= 0, number.doubleValue <= 1_000_000 else { return nil }
            return String(number.intValue)
        case "anonymize", "discard", "dry_run", "fix":
            guard let flag = jsonBool(value) else { return nil }
            return flag ? "true" : "false"
        case "variants": guard let items = value as? [[String: Any]], (1...12).contains(items.count) else { return nil }
        case "edits":
            if let text = value as? String { return text }
            guard value is [[String: String]] else { return nil }
        default: return value as? String
        }
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func serve(name: String? = nil) {
        DeveloperMCP(client: DeveloperClient(name: name)).serve(input: .standardInput, output: .standardOutput)
    }

    public func serve(input: FileHandle, output: FileHandle) {
        var line = Data()
        var oversized = false
        let requests = DeveloperInput(input)
        while let data = requests.next() {
            for chunk in data.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
                if chunk.offset > 0 {
                    if let response = respond(oversized ? Data() : line),
                       let bytes = try? JSONSerialization.data(withJSONObject: response) { output.write(bytes + [10]) }
                    line = Data()
                    oversized = false
                }
                if chunk.element.count > DeveloperWire.frameLimit - line.count { oversized = true }
                if !oversized { line.append(chunk.element) }
            }
        }
    }
}
