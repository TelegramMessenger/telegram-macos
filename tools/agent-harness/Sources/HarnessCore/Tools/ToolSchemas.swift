import Foundation

public enum ToolSchemas {
    static let bounds = ["minimum", "maximum", "maxItems"]

    static let countsOrFlags: [String: Set<String>] = ["unread_chats": ["messages"]]
    static let callLists: [String: String] = ["batch": "calls"]
    static let nameAliases = ["tool", "tool_name"]
    static let actionPrefixes = ["mcp__telegram__", "telegram__", "telegram."]
    static let argumentAliases = ["args", "params", "parameters", "input"]

    public static func relaxed(_ tool: [String: Any]) -> [String: Any] {
        guard var schema = tool["inputSchema"] as? [String: Any] else {
            return tool
        }
        schema = relax(schema)
        let name = tool["name"] as? String ?? ""
        if var properties = schema["properties"] as? [String: Any] {
            for key in countsOrFlags[name] ?? [] {
                if var property = properties[key] as? [String: Any] {
                    property["type"] = ["integer", "boolean"]
                    properties[key] = property
                }
            }
            if let key = callLists[name], var list = properties[key] as? [String: Any], var items = list["items"] as? [String: Any] {
                items.removeValue(forKey: "required")
                list["items"] = items
                properties[key] = list
            }
            schema["properties"] = properties
        }
        var tool = tool
        tool["inputSchema"] = schema
        return tool
    }

    static func lenient(_ object: [String: Any], tool: String) -> [String: Any] {
        var result = object
        for key in countsOrFlags[tool] ?? [] {
            if let flag = result[key] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue {
                result.removeValue(forKey: key)
            }
        }
        if let key = callLists[tool], let calls = result[key] as? [Any] {
            result[key] = calls.map { item -> Any in
                guard var call = item as? [String: Any] else {
                    return item
                }
                let aliases = nameAliases.filter { call[$0] is String }
                if call["name"] == nil, aliases.count == 1, let alias = aliases.first {
                    call["name"] = call.removeValue(forKey: alias)
                }
                if call["arguments"] == nil, let alias = argumentAliases.first(where: { call[$0] is [String: Any] }) {
                    call["arguments"] = call.removeValue(forKey: alias)
                }
                if let name = call["name"] as? String, let arguments = call["arguments"] as? [String: Any] {
                    let action = actionPrefixes.first { name.hasPrefix($0) }.map { String(name.dropFirst($0.count)) } ?? name
                    call["arguments"] = lenient(arguments, tool: action)
                }
                return call
            }
        }
        return result
    }

    static func relax(_ schema: [String: Any]) -> [String: Any] {
        var schema = schema
        let limits = bounds.compactMap { key in (schema[key] as? NSNumber).map { (key, $0.intValue) } }
        if !limits.isEmpty {
            bounds.forEach { schema.removeValue(forKey: $0) }
            let values = Dictionary(uniqueKeysWithValues: limits)
            let note: String
            switch (values["minimum"], values["maximum"] ?? values["maxItems"]) {
            case let (low?, high?):
                note = "\(low) to \(high)"
            case let (nil, high?):
                note = "at most \(high)"
            case let (low?, nil):
                note = "at least \(low)"
            default:
                note = ""
            }
            let description = schema["description"] as? String ?? ""
            if !note.isEmpty, !description.contains(note) {
                schema["description"] = description.isEmpty ? note.prefix(1).uppercased() + note.dropFirst() + "." : "\(description) (\(note))"
            }
        }
        if let properties = schema["properties"] as? [String: Any] {
            schema["properties"] = properties.mapValues { ($0 as? [String: Any]).map(relax) ?? $0 }
        }
        if let items = schema["items"] as? [String: Any] {
            schema["items"] = relax(items)
        }
        return schema
    }

    public static func fit(_ value: Any, to schema: [String: Any]) -> Any {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            var result = number.doubleValue
            if let low = (schema["minimum"] as? NSNumber)?.doubleValue {
                result = max(result, low)
            }
            if let high = (schema["maximum"] as? NSNumber)?.doubleValue {
                result = min(result, high)
            }
            guard result != number.doubleValue else {
                return value
            }
            return schema["type"] as? String == "integer" ? NSNumber(value: Int(result)) : NSNumber(value: result)
        }
        if var array = value as? [Any] {
            if let limit = (schema["maxItems"] as? NSNumber)?.intValue, array.count > limit {
                array = Array(array.prefix(limit))
            }
            if let items = schema["items"] as? [String: Any] {
                array = array.map { fit($0, to: items) }
            }
            return array
        }
        if let object = value as? [String: Any], let properties = schema["properties"] as? [String: Any] {
            var result = object
            for (key, item) in object {
                if let property = properties[key] as? [String: Any] {
                    result[key] = fit(item, to: property)
                }
            }
            return result
        }
        return value
    }

    public static func fit(_ body: Data, tool: String, in service: ToolService) -> Data {
        guard let schema = service.tools.first(where: { $0["name"] as? String == tool })?["inputSchema"] as? [String: Any], let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return body
        }
        let fitted = lenient(fit(object, to: schema) as? [String: Any] ?? object, tool: tool)
        guard !NSDictionary(dictionary: object).isEqual(to: fitted) else {
            return body
        }
        return (try? JSONSerialization.data(withJSONObject: fitted)) ?? body
    }
}
