import Foundation

public enum AIAssistantConfirmWidget {
    public static let prefix = "confirm:"
    public static let alwaysRequest = prefix + "always"
    public static let dictatorRequest = prefix + "dictator"

    public enum State: String, CaseIterable {
        case pending
        case approved
        case declined
        case expired
    }

    public static func data(title: String, text: String, action: String, state: State, expires: Int32?, always: String?, once: String?, reset: String?) -> String {
        return AIAssistantWidgetData.fit(trimming: text) { text in
            var object: [String: Any] = ["title": String(title.prefix(80)), "text": text, "action": String(action.prefix(24)), "state": state.rawValue]
            if state == .pending {
                object["expires"] = expires.map { Int($0) }
                object["always"] = always
                object["once"] = once
                object["reset"] = reset
            }
            return object
        }
    }

    public static func isAlways(_ data: String) -> Bool {
        return data == alwaysRequest
    }

    public static func deadline(_ data: [String: Any]) -> Int32? {
        guard data["state"] as? String == State.pending.rawValue else {
            return nil
        }
        return (data["expires"] as? NSNumber)?.int32Value
    }

    public static func expired(_ data: String?) -> String? {
        guard let data, var object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], object["state"] as? String == State.pending.rawValue else {
            return data
        }
        object["state"] = State.expired.rawValue
        object.removeValue(forKey: "expires")
        return AIAssistantWidgetData.sortedJSON(object, fallback: data)
    }

    public static func state(_ data: String?) -> State? {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any], object["action"] != nil else {
            return nil
        }
        return (object["state"] as? String).flatMap(State.init(rawValue:))
    }

    public static func answer(_ data: String) -> Bool? {
        guard data.hasPrefix(prefix) else {
            return nil
        }
        switch data.dropFirst(prefix.count) {
        case "yes", "always":
            return true
        case "no":
            return false
        default:
            return nil
        }
    }
}
