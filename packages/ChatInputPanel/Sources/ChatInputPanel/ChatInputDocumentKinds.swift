import ChatCore
import Foundation
import InputDataUI
import LoomApp

public enum ChatInputDocumentKinds {
    public static let recordingPanelID = "chat.input.recording.panel"

    public static func hasRequiredDocuments(load: (String) -> Document? = document) -> Bool { load("chat.screen") != nil && load(recordingPanelID) != nil }

    public static let ids = Dictionary(uniqueKeysWithValues: bindings.keys.map { ("chat.input.\($0)", $0) })

    private static var bundled: [String: Document] = [:]
    private static var missing: Set<String> = []

    public static func document(_ id: String) -> Document? {
        if let document = bundled[id] { return document }
        guard !missing.contains(id) else { return nil }
        do {
            let document = try LoomScreenSource.bundled(id: id, bundle: ChatCoreBundle.bundle).bundledDocument()
            bundled[id] = document
            return document
        } catch {
            NSLog("Loom screen %@ failed to load: %@", id, String(describing: error))
            missing.insert(id)
            return nil
        }
    }

    private static let bindings: [String: [String: [String]]] = {
        guard case let .record(parts)? = document("chat.screen")?.state.first(where: { $0.name == "partBindings" })?.initial else { return [:] }
        return parts.dictionary.compactMapValues { part in
            guard case let .record(events) = part else { return nil }
            return events.dictionary.compactMapValues { $0.asList?.compactMap(\.asString) }
        }
    }()

    static func apply(kind: String, name: String, arguments: [Value], state: inout [String: Value]) -> Bool? {
        guard let slots = bindings[kind]?[name] else { return nil }
        var changed = false
        for (index, key) in slots.enumerated() {
            let value = index < arguments.count ? arguments[index] : .null
            if state[key] != value { state[key] = value; changed = true }
        }
        return changed
    }
}
